const functions = require('firebase-functions');
const admin = require('firebase-admin');
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)
const axios = require('./lazy_axios'); // axios биринчи HTTP чақирувда юкланади (совуқ старт, эга 2026-12-15)
const crypto = require('crypto');
admin.initializeApp();

const db = admin.firestore();
// Махфийлик 2-қисм (эга 2026-12-15): телефон ↔ оммавий `ownerUid` (Auth uid) — фақат серверда (owner_uid.js).
const ownerUidSvc = require('./owner_uid').createOwnerUid({ db, auth: () => admin.auth() });
// `ownerUid` муҳри (tv_clips/tv_shop_items яратилишида) ва uid-калитли кўзгулар (privacy_mirrors.js).
const privacyMirrors = require('./privacy_mirrors');
const privacyOwner = privacyMirrors.createPrivacyOwner({ db, admin, ownerUidSvc });
// S2: оммавий ҳужжатлардаги админ актор майдонлари — телефон эмас, тахаллус (`users/{телефон}.actorAlias`).
const actorAliasLib = require('./actor_alias');
const actorAlias = actorAliasLib.createActorAlias({ db });
actorAliasLib.attachActorAlias(exports, { functions, requireCallerRoles, actorAlias });
// `settings/privacy` (revealDailyLimit, marshrutPushNoPhone) — 60 с кэш.
const privacySettings = require('./privacy_contact').createPrivacySettings({ db });
// Рағбат дастурлари (эга 2026-11-02) — AVA дўкони буюртмасида сарфлаш/қайтариш.
const incentivesCore = require('./incentives');
const { attachIncentives } = incentivesCore;

const settlementLedger = require('./settlement_ledger');
// Moliya himoyasi (ega 2026-12-07): o'z hisobiga amal taqiq, admin_audit tranzaksiyada, ikkinchi tasdiq.
const financeGuardsLib = require('./finance_guards');
const financeGuards = financeGuardsLib.makeFinanceGuards({ functions, db, admin });
const adminPin = require('./admin_pin');
// «Хабарлар»да фақат охирги эслатма (детерминистик admin_news ID, тўлиқ алмаштириш; эга 2026-11-28).
const adminNewsLatest = require('./admin_news_latest');
// Telefon raqami egaligi isboti (ega 2026-12-06): FAQAT Telegram bot «контакт улашиш». Darvoza
// `settings/phone_verification.gateStage` (hujjat yo'q = off): bonus, pul yechish, hamkor ro'yxati.
// `canonicalUid` — hoisted function declaration (pastda). `getMyPhoneVerification` callable shu yerda.
const phoneVerification = require('./phone_verification');
const phoneGate = phoneVerification.makePhoneVerification({ db, admin, functions, canonicalUid });
phoneGate.attach(exports);
// Шажара ядроси (S1, эга 2026-12-24): умумий ёрдамчилар `tree_core.js`да — index.js'дан кўчирилди, хулқ ўзгармаган.
// `canonicalUid`, `isUserProfileReady` — hoisted function declaration (пастда).
const treeCore = require('./tree_core').makeTreeCore({ db, admin, functions, canonicalUid, isUserProfileReady, phoneGate });
const {
  profileSelfFieldsChanged, syncSelfRelativePerson, treeComponentIdFor, treeNodeFromRelative, treeNodeIsForeign,
  treeSelfNodeIsMine, treeClaimedByOther, treeClaimedLockChanges, omitTreeClaimedLocked, treeLogId,
  treeClaimedLockedError, treeNodeEditable, treeUsersInComp, treeForeignNodeError, stripServerFields,
  writeTreeHistory, TREE_BACKFILL_VERSION, getDocsByPath, backfillTreePersons, resolveTreeRedirect,
  resolveTreeRedirects, rewriteRelativePersonRefs, rewriteComponentRelativeRefs, snapshotRelativePersonDoc,
  restoreRelativePersonDoc, undoRelativeRefChanges, deleteRelativePersonDocAdmin, ensureTreeForUid, ensureSelfNode,
  TREE_SHARED_FIELDS, TREE_LINK_FIELDS, TREE_NAME_PARTS, sameVal, treeNameKey, treeDateSame, treeSharedOf,
  treeChangedFields, syncPersonalCopies,
} = treeCore;

// Yuk birjasi — shaharlararo (yuk_listings) va tuman ichi (yuk_local_drivers).
// `digits` — hoisted function declaration (pastda), shu yerda ishlatish xavfsiz.
const { createYukIntercity } = require('./yuk_intercity');
const yukIntercity = createYukIntercity({ db, admin, digits });
const { attachYukLocal } = require('./yuk_local');
attachYukLocal(exports, { functions, db, admin });
const { attachEvCharging } = require('./ev_charging');
attachEvCharging(exports, {
  db, admin, functions, assertAdmin, callerPhone, canonicalUid, settlementLedger,
});
const { attachAssistant } = require('./assistant_chat');
attachAssistant(exports, {
  functions, db, admin, callerPhone, canonicalUid, settlementLedger,
});
// ── AVA AI созламалари — админ (С7, эга 2026-12-15): assistantAdminGetSettings, assistantAdminUpdateSettings (янги;
// оқ рўйхат + admin_audit). `requireCallerRoles` — hoisted function declaration (пастда). ──
require('./assistant_admin').attachAssistantAdmin(exports, { functions, db, admin, requireCallerRoles });
// ── /AVA AI созламалари ──
// ── Робот тушунмаган сўзлар (эга 2026-12-23, robot158): robotReportUnknown (меҳмон ҳам), adminListRobotUnknownWords,
// adminDismissRobotUnknownWord (admin_audit). ──
require('./robot_words').attachRobotWords(exports, { functions, db, admin, requireCallerRoles });
// Kuryerga push — token va «kim onlayn» manbalari (13.6.4).
// `canonicalUid` — hoisted function declaration (pastda).
const { createCourierPush } = require('./courier_push');
// `courierAuth` pastroqda e'lon qilinadi — closure chaqiruv paytida hal bo'ladi.
const courierPush = createCourierPush({ db, canonicalUid, isWorking: (id) => courierAuth.isWorking(id) });
// Ўлик FCM токенини тозалаш (эга 2026-12-14 «қўш»): фақат ўлик код + сақланган қиймат айнан ўша токен бўлса.
const fcmCleanup = require('./fcm_token_cleanup').createFcmTokenCleanup({ db, FieldValue: admin.firestore.FieldValue });
// Capability lifecycle nusxasi (manba: functions_demand/core/capabilities.js,
// paritet testi bilan). `resolveAuthorizedCourierUid` shu orqali tekshiradi.
const capabilitiesModel = require('./capabilities_model');
const driverAudience = require('./driver_audience');
// Kuryer avtorizatsiyasi: 'new' / 'finish' rejimlari + buyurtma egaligi.
const { MODES: COURIER_AUTH_MODES, makeCourierAuth } = require('./courier_auth');
// Xarid narxi faqat katalogdan (K-5): yig'ib olish va kuryer to'lovidagi mahsulot.
const { makeProcurementCatalog } = require('./procurement_catalog');
// AVA дўкони улгуржи поғоналари (эга қарори 2026-10-06) — ягона қоида.
const platformPricing = require('./platform_pricing');
// AVA дўкони етказиш ҳақи — ягона манба (T-1, эга 2026-11-28).
const platformDeliveryFee = require('./platform_delivery_fee');
const marketImages = require('./market_images');
// F-1 (ega 2026-11-28): eski «Аралаш» e'lonlari yopiq — yagona manba.
const marketAdRetired = require('./market_ad_retired');
// Муддати ўтган Аралаш эълони расмлари 3 ойдан кейин (эга 2026-12-07) — муддат белгиси шу модулдан.
const expiredPhotoPurge = require('./expired_photo_purge');
// MEDIUM-4 (аудит 2026-10-31): модул дарвозаси серверда ҳам (клиент `ServiceConfigHolder` нусхаси).
const moduleGate = require('./module_gate');
// Admin «Аҳоли бозори» рўйхати — саҳифалар ва «Яна юклаш» (2026-10-08).
const { parseMarketAdsCursor, listMarketAdsPage } = require('./admin_market_list');
// Taxi billing — 2% = farePerSeat × 4 × 2% (D-TAXI-6…23). Pul faqat
// `settlement_ledger` orqali; capability mantiqi `capabilities_model.js`
// nusxasidan (paritet testi). `notifyUserInApp` — hoisted declaration.
const { attachTaxiBilling } = require('./taxi_billing');
const { runAutoShift, hhmm: tashkentHhmm } = require('./intercity_auto_shift');
// Shaharlararo bron muddati - har bron o'z tranzaksiyasida (audit M4, 2026-10).
const intercityExpiry = require('./intercity_expiry');
// Шаҳарлараро аниқ ёш (эга 2026-12-19, розиликсиз) — туғилган сананинг ўзи ёзилмайди.
const intercityAge = require('./intercity_age');
attachTaxiBilling(exports, {
  functions, db, admin, callerPhone, canonicalUid, settlementLedger, notifyUserInApp,
  // adminGet/SetTaxiCommission (ega 2026-11-28) — admin/superadmin.
  requireCallerRoles,
});
// Mahalliy taksi — SERVER narxi (ega qarori 2026-10-07): trip yaratish,
// narx qulfi va admin tarif versiyasi. Yakunlash — pastdagi completeLocalTrip.
const { attachLocalTaxi } = require('./local_taxi');
const localTaxiGeo = require('./local_taxi');
attachLocalTaxi(exports, {
  functions, db, admin, callerPhone, canonicalUid, axios,
});
// Yo'lovchi xaritasidagi yaqin haydovchilar — `drivers` ro'yxati klientga yopiq qoladi,
// server qo'pol joy + shaffof bo'lmagan id qaytaradi (ega 2026-12-07).
const { attachLocalTaxiNearby } = require('./local_taxi_nearby');
attachLocalTaxiNearby(exports, { functions, db, callerPhone, canonicalUid });
// «Ҳудудлар ва хизматлар»: модул ҳолати фақат шу callable орқали — ўзгарган
// катаклар, конфликт текшируви ва `admin_audit` битта транзакцияда (эга,
// 2026-10-08).
const { attachModuleConfig } = require('./module_config');
attachModuleConfig(exports, { functions, db, admin, callerPhone, canonicalUid, actorAlias });
// AVA Logistics eskrou (D-11): pul faqat ledger orqali — u shu yerda;
// ORDER/SHIPMENT/LEG/custody `functions_demand` da (relay hujjati 7.6).
const { attachRelayEscrow } = require('./relay_escrow');
attachRelayEscrow(exports, {
  functions, db, admin, callerPhone, canonicalUid, settlementLedger, notifyUserInApp, requireCallerRoles,
});
// AVA Logistics NAQD yetkazish haqi (S5, ega 2026-11-14): `onRelayCashShipmentUpdate`,
// `relayCashReconcile` — YANGI nomlar, relay_escrow'ga tegmaydi (relay_cash.js izohi).
const { attachRelayCash } = require('./relay_cash');
const relayCash = attachRelayCash(exports, { functions, db, admin, canonicalUid, settlementLedger });
// Ulgurji buyurtma zanjiri, 2-bosqich (docs/ulgurji_buyurtma_zanjiri_uz.md): pul ushlash
// (escrow:wholesale:{id}) + qoldiq −N bitta tranzaksiyada; rad/bekor → qaytarish + qoldiq +N.
// Kvota va holatlar jadvali — `functions_demand` (api/core wholesale_orders.js).
const { attachWholesaleOrders } = require('./wholesale_orders');
attachWholesaleOrders(exports, {
  // S57: `relayCash` — naqd raddagi qaytish eskrousini darhol o'tkazish (bir codebase, idempotent).
  functions, db, admin, callerPhone, canonicalUid, settlementLedger, requireCallerRoles, relayCash,
});
// Улгуржи сотувчи «Сотишни тўхтатиш / қайта бошлаш» (эга 2026-12-03): маҳсулотлар яширилади, ўчирилмайди.
require('./wholesale_seller_pause').attachWholesaleSellerPause(exports, { functions, db, admin, callerPhone, canonicalUid });
// Relay kuryer haqi AVTOMATIK hamyonga (ega, 2026-10-31): EARNED → courierPayout:{s}:{l},
// xizmat haqi % ushlanadi (settings/courier_service_fee). relay_escrow.js o'zgarmaydi.
const { attachCourierPayout } = require('./courier_payout');
attachCourierPayout(exports, {
  functions, db, admin, canonicalUid, settlementLedger, requireCallerRoles,
});
// Ҳамён инвариантлари (W-1, 3-босқич): кунлик 04:00 — I-1/I-2/I-3/I-3F, ҳисобот `ledger_reconcile_runs/{сана}`,
// фарқ бўлса WALLET_PROJECTION_DRIFT log + молияга хабар. Фақат ўқийди, тузатмайди (wallet_invariants.js).
const { attachWalletInvariants } = require('./wallet_invariants');
attachWalletInvariants(exports, {
  functions, db, admin, notifyUserInApp, sendAdminTelegram: (text) => sendAnomalyTelegramMessage(text),
});
// Mijoz tasdig'i — «Oldim» / «Berdim» (D2/D7, ega qarori 2026-10-16): AVA kuryeri
// oqimlarida kuryer qadamini mijoz O'Z qurilmasida tasdiqlaydi. Sozlama faqat server:
// `server_config/customer_confirm` (standart OFF). Modul yadrolari `registerHandler`
// bilan shu yerga ulanadi (restoran: restaurant_orders.js; gilam/agro/yig'ib olish: pastda).
const { createCustomerConfirm } = require('./customer_confirm');
const customerConfirm = createCustomerConfirm({
  functions, db, admin, callerPhone, canonicalUid, requireCallerRoles, notifyUserInApp,
});
customerConfirm.attach(exports);
// «Етказилмади» (нон/бозор, гилам, сут, йиғиш) — ulanish pastda (agro bo'limidan keyin: CARPET_RELEASE_EDGES).
const deliveryFailedLib = require('./delivery_failed');
// Kafe-restoran (D-REST-1…14, 2026-10-08): buyurtma zanjiri, 2 % AVA ulushi
// (ledger), yetkazish tarifi, kuryer olish/yakun. `courierAuth` va
// `notifyCourierArrivedToCustomer` — pastdagi hoisted declaration'lar.
const { attachRestaurantOrders } = require('./restaurant_orders');
attachRestaurantOrders(exports, {
  functions, db, admin, callerPhone, canonicalUid, settlementLedger, axios, actorAlias,
  // Telefon tasdig'i darvozasi (restaurantRegister), ega 2026-12-06.
  phoneGate,
  requireCallerRoles, notifyUserInApp, COURIER_AUTH_MODES, customerConfirm,
  // Yaqin onlayn kuryerlarga «buyurtma bor» push'i (presence + token manbasi).
  courierPush,
  // `courierAuth` pastda `const` — attach paytida TDZ; modul uni chaqiruvda oladi.
  get courierAuth() { return courierAuth; },
  notifyCourierArrivedToCustomer: (phone, extra) => notifyCourierArrivedToCustomer(phone, extra),
});
// «Менинг бизнесим» маҳсулот буюртмаси AVA курьери билан (эга 2026-11-03): МАВЖУД курьер тизими
// (`orders` type 'business', delivery_routes, courier_auth, courier_push, customer_confirm, delivery_failed).
// Босқич `server_config/business_orders` (сукут OFF). Эски `orders` callable'лари уни ресторан каби четлайди.
const businessOrdersLib = require('./business_orders');
const isBusinessOrder = businessOrdersLib.isBusinessOrder;
const businessOrdersApi = businessOrdersLib.attachBusinessOrders(exports, {
  functions, db, admin, callerPhone, canonicalUid, settlementLedger, axios,
  requireCallerRoles, notifyUserInApp, COURIER_AUTH_MODES, customerConfirm, courierPush,
  get courierAuth() { return courierAuth; },
  notifyCourierArrivedToCustomer: (phone, extra) => notifyCourierArrivedToCustomer(phone, extra),
});
// «Бозорлар» STAGE 11 (эга 2026-11-16): катта маиший техника етказиш нархи СЎРОВИ — биринчи жавоб берган
// админ/курьер нархи; буюртма шу placeOrder йўли орқали (delivery_quotes.js).
require('./delivery_quotes').attachDeliveryQuotes(exports, {
  functions, db, admin, callerPhone, canonicalUid, requireCallerRoles, notifyUserInApp, COURIER_AUTH_MODES, courierPush,
  get courierAuth() { return courierAuth; },
  businessOrders: businessOrdersApi,
});
// Таом кухналари умумий рўйхати (D-REST-24, 2026-10-19): сотувчи ўз кухна номини
// дубликатсиз қўшади; админ яширади.
const { attachRestaurantCuisines } = require('./restaurant_cuisines');
attachRestaurantCuisines(exports, { functions, db, admin, callerPhone, canonicalUid, requireCallerRoles });
// Таом ўчирилса унинг АВАГрам видеоси ҳам ўчади (D-REST-30); медиани `onTvClipDeleted` тозалайди.
const { attachRestaurantDishVideoCleanup } = require('./restaurant_dish_video');
attachRestaurantDishVideoCleanup(exports, { functions, db });
// Таом баҳоси (D-REST-18, 2026-10-19): фақат етказилган буюртма бўйича, 1–5; агрегат — алоҳида ҳужжатда.
const { attachRestaurantDishRatings } = require('./restaurant_dish_ratings');
attachRestaurantDishRatings(exports, { functions, db, admin, callerPhone, canonicalUid });
// Бўлимлар индекси (S3, D-REST-33): таом ёзилса/ресторан ўзгарса/баҳо тушса `restaurant_dish_index` қайта ҳисобланади.
const { attachRestaurantDishIndex } = require('./restaurant_dish_index');
attachRestaurantDishIndex(exports, { functions, db });
const { attachRestaurantSectionsConfig } = require('./restaurant_sections_config');
attachRestaurantSectionsConfig(exports, { functions, db, admin, canonicalUid, requireCallerRoles, actorAlias });
// Мавсумий бўлимлар ва Рамазон жадвали (D-REST-22/39): settings/restaurant_seasons, settings/restaurant_ramadan — версияли, фақат CF.
const { attachRestaurantSeasons } = require('./restaurant_seasons');
attachRestaurantSeasons(exports, { functions, db, admin, requireCallerRoles });
// «Бозорлар» таксономияси (1-босқич, эга 2026-11-15): taxonomy/markets — версияли, фақат шу callable, тарих + admin_audit.
const { attachMarketTaxonomy } = require('./market_taxonomy');
attachMarketTaxonomy(exports, { functions, db, admin, requireCallerRoles, actorAlias });
// «Бозорлар» 2a (эга 2026-11-15): олдиндан модерация (ҳамма бозор), 30 кунлик муддат → 'expired', янгилаш → 'pending'.
const { attachMarketModeration } = require('./market_moderation');
attachMarketModeration(exports, {
  functions, db, admin, requireCallerRoles, notifyUserInApp, canonicalUid, callerPhone, privacyOwner, ownerUidSvc, actorAlias,
});
// Махфийлик 2-қисм (эга 2026-12-15): tv_public_profiles/tv_shops → uid-калитли кўзгулар (`onTvPublicProfileMirror`,
// `onTvShopMirror` — янги; фақат сервер ёзади).
privacyMirrors.attachPrivacyMirrors(exports, { functions, db, admin, ownerUidSvc, privacyOwner });
// `revealContact` (рақам фақат босилганда, кунлик чегара, аудит) ва `tvFollow` (uid бўйича обуна) — янги callable'лар.
require('./privacy_contact').attachPrivacyContact(exports, {
  functions, db, admin, callerPhone, canonicalUid, ownerUidSvc, privacySettings,
});
// Сервер қидируви (2026-11-16): tv_shop_items + realty_listings `searchTokens` — фақат шу триггерлар ёзади.
const { attachMarketSearchTokens } = require('./market_search_tokens');
attachMarketSearchTokens(exports, { functions, db });
// AVAGram лайк кўзгуси (эга 2026-12-15): tv_clips/{clipId}/likes/{likerId} → users/{likerId}/liked_tv_clips/{clipId}
// (`onTvClipLikeWritten` — янги; фақат сервер ёзади). Илова лента ойнаси лайк ҳолатини 30 тадан битта сўров билан ўқийди.
require('./tv_liked_mirror').attachTvLikedMirror(exports, { functions, db });
// ── w3-extras: сийрак бозор учун сервер рўйхати (эга 2026-12-15 «қўш») — market_lists/{market}; onMarketListItemWrite
// (фақат белги), buildMarketLists (5 дақ, белги ўзгармаса ўтказиб юборади) — янги. ──
require('./market_lists_build').attachMarketLists(exports, { functions, db, admin });
// Ўчирилган маҳсулот абадий қолмасин (эга 2026-12-03): `status: deleted` → эганинг ўз расмлари Storage'дан, ҳужжат —
// тўлиқ ўчирилади (`onShopItemDeletedPurge`; қолдиқ — tools/purge_deleted_shop_items.js).
// 2026-12-18: + 320/1600 px рўйхатлари, `tv_shop_u/<uid>/` (эга uid'и — ownerUidSvc), бутунлай ўчирилган ҳужжат
// (`onShopItemHardDeletedPurge` — янги). Таҳрирда олиб ташланган расмга тегилмайди (лид қарори 2026-12-18).
require('./shop_item_purge').attachShopItemPurge(exports, { functions, db, admin, canonicalUid, ownerUidSvc });
// Давра албоми (эга 2026-12-07): юкловчи ўз суратини даврадан чиққандан кейин ҳам ўчира олади (сервер, эгалик — ёзувдан).
require('./circle_album').attachCircleAlbum(exports, { functions, db, admin, callerPhone, canonicalUid });
// Карточка белгиси (эга 2026-11-19): «−N%» (модерация) · «Акция» · «Сўнгги доналар» · «Янги» — нарх тарихи сервери.
const { attachProductPromo } = require('./product_promo');
attachProductPromo(exports, { functions, db, admin, requireCallerRoles, notifyUserInApp, actorAlias });
// «AVA Супермаркет» 1-босқич (эга 2026-11-20): platform_products таклифлари + orders type 'platform' subtype 'supermarket',
// фақат ҳамён, тортиладиган товарга +% ушлаб туриш, етказиш ҳақи = settings/app.platformDeliveryFeePercent. Фақат ЯНГИ функциялар.
const { attachSupermarket } = require('./supermarket');
const supermarketApi = attachSupermarket(exports, {
  functions, db, admin, callerPhone, canonicalUid, requireCallerRoles, settlementLedger, notifyUserInApp,
  // Telefon tasdig'i darvozasi (partnerRegisterSupermarket), ega 2026-12-06.
  phoneGate,
  // Ҳамкор «Тайёр» → буюртма ҳолати (эга 2026-12-03): админ доскаси билан бир хил патч (function declaration — hoisted).
  buildOrderStatusPatch,
  // Етишмовчиликда охирги маҳсулот олинса — буюртма бекор + тўлиқ қайтим (эга 2026-12-03 аудит «тузат»; hoisted).
  prepareOrderCancelInTx, commitOrderCancelInTx,
});
// «AVA Супермаркет» 2-босқич (эга 2026-11-21): Excel импорт (фақат админ) — Улгуржи импорти парсер/расм қатламлари + ягона таклиф ёзиш йўли.
const { attachSupermarketImport } = require('./supermarket_import');
attachSupermarketImport(exports, { functions, db, admin, smApi: supermarketApi });
// СМ каталоги «ўзгариш белгиси» (эга 2026-12-07, вариант A): platform_products / taxonomy/supermarket ёзилса —
// settings/sm_catalog_version ошади (бирлаштирилган, ≤ 1 ёзиш / 2 с); илова фақат шу ҳужжатни ўқиб, каталогни керак бўлсагина
// қайта юклайди. onSmCatalogOfferWrite, onSmCatalogTaxonomyWrite — янги.
require('./sm_catalog_version').attachSmCatalogVersion(exports, { functions, db, admin });
// «Нарх воситалари» 1-босқич (эга 2026-12-13): кунлик энг арзон нарх индекси (гуруҳ × нав × вилоят) — smPriceIndexNightly;
// шубҳали арзон таклиф (медианадан 50 %дан ортиқ арзон) индексга кирмайди, sm_price_flags'га тушади.
require('./sm_price_index').attachSmPriceIndex(exports, { functions, db, admin });
// «Нарх назорати» (эга 2026-12-14): админ — шубҳали нарх белгилари рўйхати, қарор («Нарх тўғри» / «Таклифни яшириш» —
// таклиф модерацияга қайтади, ҳамкорга хабар), индекс созламалари (admin_audit билан). adminListSmPriceFlags,
// adminReviewSmPriceFlag, adminGetSmPriceIndexSettings, adminSetSmPriceIndexSettings — янги.
require('./sm_price_admin').attachSmPriceAdmin(exports, { functions, db, admin, smApi: supermarketApi, canonicalUid, notifyUserInApp });
// «AVA Супермаркет» 3-босқич (эга 2026-11-21): фақат ҳисоботлар — харид режаси + кунлик статистика (тизим ҳеч нарса сотиб олмайди).
const { attachSupermarketReports } = require('./supermarket_reports');
attachSupermarketReports(exports, { functions, db, admin, requireCallerRoles });
// «Туғилган кун ва байрам саватчаси» (эга 2026-11-26): holiday_occasions/holiday_baskets (админ), ақлли сават, эслатмалар
// (қариндошлар туғилган кунлари + байрамлар), совға PII тозалаш, қариндошлар бонуси (мавжуд рағбат тизими). Фақат ЯНГИ функциялар.
const { attachHoliday } = require('./holiday');
attachHoliday(exports, { functions, db, admin, callerPhone, canonicalUid, requireCallerRoles, notifyUserInApp, actorAlias });
// Оила боғланиши ўзаро тасдиқ + бонус (эга 2026-11-28): inviteSpouse/respondSpouseInvite/unlinkSpouse, inviteRelative/
// respondRelativeInvite/unlinkRelative, getMyFamilyLinks, adminUpsertFamilyBonusProgram, adminGetFamilyBonusPrograms.
// «AVA оилавий бонус» (эга 2026-12-24 D1–D7, SPEC §14а): ягона версияли конфиг (incentive_programs/ava_family_bonus),
// рўйхат/қариндош/машина грантлари, буюртма сарф қоидаси, admin callable'лар (таҳрир — фақат superadmin).
const familyBonusModule = require('./family_bonus');
const familyBonusApi = familyBonusModule.attachFamilyBonus(exports, {
  functions, db, admin, requireCallerRole, notifyUserInApp, isPhoneVerified: phoneVerification.isPhoneVerified,
});
const familyLinksModule = require('./family_links');
const { attachFamilyLinks } = familyLinksModule;
// Қайтган API сақланади (S1 §10.4, B16): шажара claim'и бонуси ва Undo'си шу функциялар орқали (ҲОЗИРГИ шартлар).
const familyLinksApi = attachFamilyLinks(exports, {
  functions, db, admin, callerPhone, canonicalUid, requireCallerRoles, notifyUserInApp, phoneGate,
  familyBonus: familyBonusApi,
  // S1 §10.5: тасдиқланган FamilyLinks боғланиши шажарага жойлаштирилади (катта компонент — `queued`, миграция воситаси).
  onFamilyLinkAccepted: (a) => treeCore.placeFamilyLinkInTree(a.pairKey,
    { maxAbsorb: require('./tree_fl_place').TREE_FL_HOOK_MAX_ABSORB, runId: 'hook' }),
});
// «Туғилган кунингизни киритинг» пуш (эга 2026-11-28, 9-банд): users.birthDate йўқларга, settings/birthday_prompt
// босқичи (ҳужжат йўқ = OFF); 4 кун кунига бир марта, 7 кун танаффус, кейин ҳар якшанба (birthday_prompt_state).
// birthdayPromptDaily, adminGet/SetBirthdayPromptSettings.
const { attachBirthdayPrompt } = require('./birthday_prompt');
attachBirthdayPrompt(exports, { functions, db, admin, requireCallerRoles, notifyUserInApp });
// «Бугун AVA'да» (эга 2026-12-17): dailyDigestRun (кунига 1 марта, 04:17) — туман бўйича 24 соатлик янгиликлар/имкониятлар сонлари
// (district_digest, settings/daily_digest босқичи; ҳужжат йўқ = OFF); getMyDigest — «Сизни кутаётганлар» (фақат ўзиники).
require('./daily_digest').attachDailyDigest(exports, { functions, db, admin, callerPhone, canonicalUid });
// «Автомобил суғуртаси» (эга 2026-11-28): ариза → админ нарх жадвали (версия) → ҳамён/бонус/мой чегирмаси → агент полис
// юклайди → муддат профилга; 4/3 кун эслатма; машина рағбати (бонус ёки мой дастури, сервис маркази ҳисоботи). Фақат ЯНГИ функциялар.
const { attachCarInsurance } = require('./car_insurance');
attachCarInsurance(exports, { functions, db, admin, callerPhone, canonicalUid, requireCallerRoles, notifyUserInApp,
  // «AVA оилавий бонус» машина бонуси фаоллашуви (Q9/Q10): сервис маркази ҳисоботидаги рақам. `familyBonusApi` — пастда
  // `const` (TDZ): чақирув пайтида олинади.
  onCarServiced: (a) => familyBonusApi.activateCarBonus(a) });
// «Splash реклама» (эга 2026-11-28): adminUpsertSplashAd/adminDeleteSplashAd (admin_audit), recordSplashImpressions (кунлик йиғма);
// пуллик: splashAdGetPurchaseInfo/Quote/Purchase/ListMyOrders, adminModerateSplashAdOrder, adminSplashAd{GetSettings,SaveConfig,PublishTariff}, splashAdsExpireDaily.
const { attachSplashAds } = require('./splash_ads');
// sendAdminTelegram — янги буюртма модераторларга (эга 2026-11-29, 5a; wallet_invariants билан бир хил йўл).
attachSplashAds(exports, {
  functions, db, admin, callerPhone, canonicalUid, requireCallerRoles, notifyUserInApp,
  sendAdminTelegram: (text) => sendAnomalyTelegramMessage(text),
});

// «Ўқув марказлари ва репетиторлар» (эга 2026-11-28): tutorSaveProfile, tutorTrack, adminTutorSetState, tutorsTgRefresh.
const { attachTutors } = require('./tutors');
attachTutors(exports, { functions, db, admin, callerPhone, canonicalUid, requireCallerRoles });
// Админ ўчириши (2026-10-19; торайтирилди 2026-10-20): ҳақиқий ўчириш фақат superadmin — support_chat (шахсий маълумот талаби) ва
// 365 кундан эски resolved risk_event; admin_news — қайтариб олинади, чат — архивга олинади. Ҳаммаси callable, audit билан (§41).
const { attachAdminDeleteRecord } = require('./admin_delete_record');
attachAdminDeleteRecord(exports, { functions, db, admin, requireCallerRoles });
const { attachAdminRetractArchive } = require('./admin_retract_archive');
attachAdminRetractArchive(exports, { functions, db, admin, requireCallerRoles });
// Стол бронь (S5, D-REST-23/38): AVA хизмат ҳақи ресторан ҳамёнидан бронни қабул қилишда ечилади; сўров/қабул/рад/бекор,
// админ қайтариши ва `settings/restaurant_bookings` (версияланган, ҳужжат йўқ = OFF).
const restaurantOrdersLib = require('./restaurant_orders');
const { attachRestaurantBookings } = require('./restaurant_bookings');
attachRestaurantBookings(exports, {
  functions, db, admin, callerPhone, canonicalUid, settlementLedger, requireCallerRoles, notifyUserInApp, actorAlias,
  isOpenAt: restaurantOrdersLib.isOpenAt, tashkentLabel: restaurantOrdersLib.tashkentLabel,
  EARNINGS_ACCOUNT: restaurantOrdersLib.EARNINGS_ACCOUNT,
});
// Kuryer vazifa haqi FOIZI - gilam / agro / yig'ib olish (D5, ega qarori
// 2026-10-16): admin sozlamasi (versiya, tarix, audit) va hisob yordamchilari.
const courierTaskPayout = require('./courier_task_payout');
courierTaskPayout.attachCourierTaskPayout(exports, { functions, db, admin, requireCallerRoles });
// Admin «qotib qolgan vazifalar» ro'yxati (D6, ega qarori 2026-10-16) - faqat o'qish.
const { attachAdminStaleTasks } = require('./admin_stale_tasks');
attachAdminStaleTasks(exports, { functions, db, requireCallerRoles });
// «Харажатлар ҳисоботи» — AVA SYSTEM GUARD 3.3 «минимал Guard» (эга 2026-12-06): Budget → Pub/Sub `onBillingBudgetAlert`,
// кунлик 09:00 Тошкент Cloud Monitoring ҳисоботи `opsCostReportDaily` (ёзилгач эга рақамига push + «Хабарлар» —
// `notifyUserInApp`, эга 2026-12-25), ўқиш `getOpsCostReport` (ФАҚАТ эга рақами, эга 2026-12-25). Фақат ЯНГИ функциялар,
// ҳар бири ўз builder'ида (minInstances йўқ). Telegram — кейин (`notifyReport`).
require('./ops_cost_report').attachOpsCostReport(exports, { functions, db, admin, callerPhone, canonicalUid, notifyUserInApp });
// «Барча буюртмалар» (D-ALL-1…11, 2026-10-11): `order_index` триггерлари
// ва админ бўлим рухсатлари (docs/barcha_buyurtmalar_taklifi_uz.md).
const { attachOrderIndex } = require('./order_index');
attachOrderIndex(exports, { db, admin });
// Улгуржи бозор ҳудуди (сотувчи манзилидан) ва эски синов товарлари
// (D-GEO-10/14, 2026-10-11).
const { attachWholesaleGeo } = require('./wholesale_geo');
attachWholesaleGeo(exports, { functions, db, admin });
const { attachAdminSectionGrants } = require('./admin_section_grants');
attachAdminSectionGrants(exports, {
  functions, db, admin, canonicalUid, requireCallerRoles,
  PANEL_ROLES: adminPin.PANEL_ROLES,
});
// Хитой бозори «Сўров қолдириш» (2026-10-20, ega: variant A — operator WeChat'га қўлда юборади). Босқич: china_inquiry_config/main (сукут — OFF).
const { attachChinaInquiries } = require('./china_inquiries');
attachChinaInquiries(exports, {
  functions, db, admin, callerPhone, canonicalUid, requireCallerRoles, notifyUserInApp,
});
// Улгуржи/Хитой Excel юклаш (эга 2026-11-19): wholesaleImportTemplate/Preview/Confirm — янги, фақат тасдиқланган сотувчи.
const { attachWholesaleImport } = require('./wholesale_import');
attachWholesaleImport(exports, { functions, db, admin, callerPhone, canonicalUid });
// «Менинг бизнесим» каталоги Excel импорти (эга 2026-11-29, заводлар «барчасини тузат»): Улгуржи двигатели қайта ишлатилади.
// businessCatalogImport{Template,Preview,Confirm} — янги.
const { attachBusinessCatalogImport } = require('./business_catalog_import');
attachBusinessCatalogImport(exports, { functions, db, admin, callerPhone, canonicalUid });
// «Расмларни оммавий юклаш» (эга 2026-11-29): SKU файл номи бўйича расмлар — Улгуржи/Хитой сотувчиси, супермаркет админи ва ҳамкори.
// wholesaleBulkImages*, adminSupermarketBulkImages*, partnerSupermarketBulkImages* (Preview/Confirm) + cleanupImportStaging — янги.
const { attachBulkImages } = require('./bulk_images');
attachBulkImages(exports, { functions, db, admin, callerPhone, canonicalUid, smApi: supermarketApi });
// Улгуржи/Хитой «Буюртма ёзиш» — харидор ↔ эълон эгаси чати (ega qarori 2026-11-01). `resolveFcmToken` — hoisted.
const { attachDealChats } = require('./deal_chats');
attachDealChats(exports, {
  functions, db, admin, callerPhone, canonicalUid, resolveFcmToken,
  // Ўлик токенни тозалаш учун — resolveFcmToken ўқийдиган ҳужжатлар (эга 2026-12-14; hoisted).
  fcmTokenRefs: fcmTokenRefsForPhone,
});
// «Бошқа фойдаланувчига push» — сервер муносабатни текширади (эга 2026-12-06): sendUserNotification → `notifications`
// (мавжуд `onNotificationCreate` юборади). Клиентнинг тўғридан-тўғри ёзиши фақат эски APK учун (rules). `intercityPhoneMatch` — hoisted.
const { attachUserNotifications } = require('./user_notifications');
attachUserNotifications(exports, {
  functions, db, admin, callerPhone, canonicalUid, phoneMatch: intercityPhoneMatch,
});
// Бизнес харитаси (2026-10-23, ega): объектни эгаси қўшади, админ фақат таҳрирлайди/ўчиради. Дарвоза — мижозда (`business_map` модули).
const { attachBusinessDirectory } = require('./business_directory');
attachBusinessDirectory(exports, {
  functions, db, admin, callerPhone, canonicalUid, requireCallerRoles, notifyUserInApp, actorAlias,
});
// «Ишлаб чиқарувчи завод/фабрикалар» (эга 2026-11-28): завод = `businesses` (manufacturing) объекти; эга ўзи
// улайди (Улгуржи, видео, вакансия, AVA'га таъминот), «Тасдиқланган ишлаб чиқарувчи» — AUTO/MANUAL + audit.
const { attachFactories } = require('./factories');
attachFactories(exports, {
  functions, db, admin, callerPhone, canonicalUid, requireCallerRoles, notifyUserInApp,
});
// Moderatsiya rejimlari (AVTO/QO'LDA) — yagona registr + o'quvchi + yozuvchi (audit) (ega 2026-11-28, audit C-1).
const moderationModes = require('./moderation_modes');
moderationModes.attachModerationModes(exports, { functions, db, admin, requireCallerRoles });
// «Вакансиялар» (эга 2026-11-28): `submitJobAd` type 'work' нинг `vacancy` шакли.
const jobVacancy = require('./job_vacancy');
// Ҳисобни автоматик ўчириш (2026-10-24, ega; docs/hisobni_ochirish_2026-10-24_uz.md). Дарвоза: `settings/account_deletion`
// { enabled: true } — ҳужжат йўқ ёки enabled≠true бўлса ЁПИҚ (callable'лар ACCOUNT_DELETION_DISABLED беради, режали ижро ҳеч нарса қилмайди).
const { attachAccountDeletion } = require('./account_deletion');
attachAccountDeletion(exports, { functions, db, admin, callerPhone, canonicalUid, requireCallerRoles });
// Намуна кафе/уй ошпазлари (2026-10-23, ega): ҳақиқий 3 та тасдиқланган субъект бўлгач (тури бўйича) намуналар автоматик ўчади.
const { attachRestaurantDemoCleanup } = require('./restaurant_demo');
attachRestaurantDemoCleanup(exports, { functions, db, admin });
// Кўчмас мулк Кластери — `ownerGeoStamp` пастдаги hoisted declaration.
const { attachRealty } = require('./realty');
attachRealty(exports, {
  functions, db, admin, callerPhone, canonicalUid, ownerGeoStamp, assertAdmin,
  notifyUserInApp, settlementLedger, actorAlias,
  // Уйнинг ўз тумани (D-GEO-11) — Аҳоли бозоридаги текширув (hoisted).
  propertyGeoStamp: (uid, data) => marketAdGeoStamp(uid, data),
});
// Эълон ўчирилса унинг АВАГрам видеоси ҳам ўчади (эга қарори 2026-10-19); медиани `onTvClipDeleted` тозалайди.
const { attachRealtyVideoCleanup } = require('./realty_video');
attachRealtyVideoCleanup(exports, { functions, db });
// Маҳсулот видеоси ≤10 с (эга 2026-12-07, B-вариант): getProductVideoAccess, adminGet/SetProductVideoConfig,
// onWholesaleProductDeleted; маҳсулотдаги `video` белгисини transcode/onTvClipApproved/onTvClipDeleted ёзади.
const { attachProductVideo } = require('./product_video');
const productVideoSvc = attachProductVideo(exports, { functions, db, admin, callerPhone, canonicalUid, requireCallerRoles });
// «Шундай уй чиқса, хабар бер» (эга қарори 2026-10-08) — `realty_alerts.js`.
const { attachRealtyAlerts } = require('./realty_alerts');
attachRealtyAlerts(exports, {
  functions, db, admin, callerPhone, canonicalUid,
});
require('./content_complaints').attachContentComplaints(exports, { functions, db, admin, callerPhone, canonicalUid }); // ресторан/таом/кўчмас мулк шикояти (2026-10-25)
// Курьер тоифалари: туман / вилоят / республика + админ Авто/Мануал (эга қарори 2026-10-31).
require('./courier_scopes').attachCourierScopes(exports, {
  functions, db, admin, callerPhone, canonicalUid, requireCallerRoles, caps: capabilitiesModel,
});

const DEVICE_BINDING_MAX_FAILED = 5;
/** Soft cooldown (Faza 1) — 24 soat hard block o‘rniga. */
const DEVICE_BINDING_BLOCK_MS = 30 * 60 * 1000;
const DEVICE_TRANSFER_TTL_MS = 30 * 60 * 1000;
const DEVICE_TRUST_LIMITED_MS = 24 * 60 * 60 * 1000;
const DEVICE_TRANSFER_MAX_PER_DAY = 5;
// Qurilma xavfsizligi (ega 2026-11-28): audit, rate limit, «Йўқ» → 24 s blok, admin ko'rigi.
// `canonicalUid`, `notifyUserInApp` — hoisted function declaration (pastda).
const deviceSecurity = require('./device_security');
const deviceSec = deviceSecurity.makeDeviceSecurity({
  db, admin, functions, canonicalUid, notifyUserInApp,
});
// Saqlash kaliti = sha256(xom hash) + o'tish davri + App Check (ega 2026-12-06, «розиман» b/c).
const deviceKeys = require('./device_binding_keys');
const deviceSecCfg = require('./device_security_config').makeDeviceSecurityConfig({ db, functions });

/** Offline / hujjat yo'q — Dart [PassengerCancelRulesConfig.defaults] bilan sinxron. */
const PASSENGER_CANCEL_RULES_DEFAULTS = {
  cancelLimit: 5,
  windowMinutes: 10,
  blockMinutes: 10,
};

let cachedPassengerCancelRules = null;
let passengerCancelRulesCacheTime = 0;
const PASSENGER_CANCEL_RULES_CACHE_TTL_MS = 60 * 1000;

function passengerCancelRulesFromDefaults() {
  return {
    cancelLimit: PASSENGER_CANCEL_RULES_DEFAULTS.cancelLimit,
    windowMinutes: PASSENGER_CANCEL_RULES_DEFAULTS.windowMinutes,
    blockMinutes: PASSENGER_CANCEL_RULES_DEFAULTS.blockMinutes,
    windowMs: PASSENGER_CANCEL_RULES_DEFAULTS.windowMinutes * 60 * 1000,
    blockMs: PASSENGER_CANCEL_RULES_DEFAULTS.blockMinutes * 60 * 1000,
  };
}

/** `config/passenger_cancel_block` — marshrut (60s kesh). */
async function getPassengerCancelRules() {
  const now = Date.now();
  if (cachedPassengerCancelRules &&
      (now - passengerCancelRulesCacheTime) < PASSENGER_CANCEL_RULES_CACHE_TTL_MS) {
    return cachedPassengerCancelRules;
  }

  try {
    const doc = await db.collection('config').doc('passenger_cancel_block').get();
    if (doc.exists) {
      const d = doc.data() || {};
      const windowMinutes = Number(d.windowMinutes) ||
          PASSENGER_CANCEL_RULES_DEFAULTS.windowMinutes;
      const blockMinutes = Number(d.blockMinutes) ||
          PASSENGER_CANCEL_RULES_DEFAULTS.blockMinutes;
      cachedPassengerCancelRules = {
        cancelLimit: Number(d.cancelLimit) ||
            PASSENGER_CANCEL_RULES_DEFAULTS.cancelLimit,
        windowMinutes,
        blockMinutes,
        windowMs: windowMinutes * 60 * 1000,
        blockMs: blockMinutes * 60 * 1000,
      };
    } else {
      cachedPassengerCancelRules = passengerCancelRulesFromDefaults();
    }
  } catch (e) {
    console.error('getPassengerCancelRules:', e);
    cachedPassengerCancelRules = passengerCancelRulesFromDefaults();
  }

  passengerCancelRulesCacheTime = now;
  return cachedPassengerCancelRules;
}

async function applyPassengerCancelBlock(stateRef) {
  const rules = await getPassengerCancelRules();
  const snap = await stateRef.get();
  const now = Date.now();

  let cancelCount = 0;
  let firstCancelAt = now;
  let blockedUntil = null;

  if (snap.exists) {
    const d = snap.data() || {};
    blockedUntil = d.blockedUntil?.toMillis?.() ?? null;
    firstCancelAt = d.firstCancelAt?.toMillis?.() ?? now;
    cancelCount = d.cancelCount ?? 0;

    if (blockedUntil && now < blockedUntil) {
      return { blocked: true, cancelCount };
    }

    if (now - firstCancelAt > rules.windowMs) {
      cancelCount = 0;
      firstCancelAt = now;
    }
  }

  cancelCount += 1;

  if (cancelCount >= rules.cancelLimit) {
    await stateRef.set({
      cancelCount,
      firstCancelAt: admin.firestore.Timestamp.fromMillis(firstCancelAt),
      blockedUntil: admin.firestore.Timestamp.fromMillis(
          now + rules.blockMs),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    return { blocked: true, cancelCount };
  }
  await stateRef.set({
    cancelCount,
    firstCancelAt: admin.firestore.Timestamp.fromMillis(firstCancelAt),
    blockedUntil: null,
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  return { blocked: false, cancelCount };
}

/** Local taxi: accepted дан кейинги бекор зинаси.
 *  3 = енгил огоҳ; 4 = қаттиқ (қизил); 5+ = 15 дақ блок.
 *  Счёт муваффақ complete да нолга (қаранг completeLocalTrip).
 */
const LOCAL_CANCEL_SOFT_WARN_AT = 3;
const LOCAL_CANCEL_HARD_WARN_AT = 4;
const LOCAL_CANCEL_BLOCK_AT = 5;
const LOCAL_CANCEL_BLOCK_MS = 15 * 60 * 1000;

async function applyLocalTaxiCancelBlock(userPhone, { tripRef } = {}) {
  const phone = digits(userPhone);
  if (phone.length < 9) {
    return {
      blocked: false,
      softWarning: false,
      hardWarning: false,
      cancelCount: 0,
      level: 'none',
    };
  }
  const stateRef = db.collection('users').doc(phone)
      .collection('local_taxi_block').doc('state');

  return db.runTransaction(async (t) => {
    if (tripRef) {
      const tripSnap = await t.get(tripRef);
      if (!tripSnap.exists) {
        return {
          blocked: false,
          softWarning: false,
          hardWarning: false,
          cancelCount: 0,
          level: 'none',
          skipped: true,
        };
      }
      const trip = tripSnap.data() || {};
      if (trip.localTaxiBlockCounted === true) {
        return {
          blocked: false,
          softWarning: false,
          hardWarning: false,
          cancelCount: Number(trip.localCancelFeedback?.cancelCount || 0),
          level: trip.localCancelFeedback?.level || 'none',
          remaining: trip.localCancelFeedback?.remaining != null
              ? trip.localCancelFeedback.remaining
              : null,
          blockMinutes: trip.localCancelFeedback?.blockMinutes != null
              ? trip.localCancelFeedback.blockMinutes
              : null,
          alreadyCounted: true,
        };
      }
    }

    const snap = await t.get(stateRef);
    const now = Date.now();

    let cancelCount = 0;
    let blockedUntil = null;

    if (snap.exists) {
      const d = snap.data() || {};
      blockedUntil = d.blockedUntil?.toMillis?.() ?? null;

      if (blockedUntil && now < blockedUntil) {
        const result = {
          blocked: true,
          softWarning: false,
          hardWarning: false,
          cancelCount: d.cancelCount ?? 0,
          level: 'block',
          blockMinutes: Math.ceil((blockedUntil - now) / 60000),
        };
        if (tripRef) {
          t.update(tripRef, {
            localTaxiBlockCounted: true,
            localCancelFeedback: {
              level: result.level,
              cancelCount: result.cancelCount,
              remaining: null,
              blockMinutes: result.blockMinutes,
            },
          });
        }
        return result;
      }

      if (blockedUntil && now >= blockedUntil) {
        cancelCount = 0;
        blockedUntil = null;
      } else {
        cancelCount = d.cancelCount ?? 0;
      }
    }

    cancelCount += 1;

    let result;
    if (cancelCount >= LOCAL_CANCEL_BLOCK_AT) {
      t.set(stateRef, {
        cancelCount,
        blockedUntil: admin.firestore.Timestamp.fromMillis(
            now + LOCAL_CANCEL_BLOCK_MS),
        firstCancelAt: admin.firestore.FieldValue.delete(),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      }, { merge: true });
      result = {
        blocked: true,
        softWarning: false,
        hardWarning: false,
        cancelCount,
        level: 'block',
        blockMinutes: Math.round(LOCAL_CANCEL_BLOCK_MS / 60000),
        remaining: 0,
      };
    } else {
      const softWarning = cancelCount === LOCAL_CANCEL_SOFT_WARN_AT;
      const hardWarning = cancelCount === LOCAL_CANCEL_HARD_WARN_AT;
      let level = 'none';
      if (hardWarning) level = 'hard';
      else if (softWarning) level = 'soft';

      t.set(stateRef, {
        cancelCount,
        blockedUntil: null,
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      }, { merge: true });
      result = {
        blocked: false,
        softWarning,
        hardWarning,
        cancelCount,
        level,
        remaining: LOCAL_CANCEL_BLOCK_AT - cancelCount,
      };
    }

    if (tripRef) {
      t.update(tripRef, {
        localTaxiBlockCounted: true,
        localCancelFeedback: {
          level: result.level || 'none',
          cancelCount: result.cancelCount || 0,
          remaining: result.remaining != null ? result.remaining : null,
          blockMinutes: result.blockMinutes != null
              ? result.blockMinutes
              : null,
        },
      });
    }
    return result;
  });
}

async function resetLocalTaxiCancelBlock(userPhone) {
  const phone = digits(userPhone);
  if (phone.length < 9) return;
  const stateRef = db.collection('users').doc(phone)
      .collection('local_taxi_block').doc('state');
  await stateRef.set({
    cancelCount: 0,
    blockedUntil: null,
    firstCancelAt: null,
    resetReason: 'trip_completed',
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  }, { merge: true });
}

const MARSHRUT_CANCEL_WARN_AT = 5;
const MARSHRUT_CANCEL_BLOCK_AT = 7;
const MARSHRUT_CANCEL_BLOCK_MS = 10 * 60 * 1000;

async function applyMarshhrutCancelBlock(userPhone) {
  const phone = digits(userPhone);
  if (phone.length < 9) {
    return { blocked: false, warning: false };
  }

  const ref = db.collection('users').doc(phone)
      .collection('marshrut_block').doc('state');
  const snap = await ref.get();
  const now = Date.now();

  let cancelCount = 0;
  let blockedUntil = null;

  if (snap.exists) {
    const d = snap.data() || {};
    blockedUntil = d.blockedUntil?.toMillis?.() ?? null;

    if (blockedUntil && now < blockedUntil) {
      return { blocked: true, warning: false };
    }

    if (blockedUntil && now >= blockedUntil) {
      cancelCount = 0;
      blockedUntil = null;
    } else {
      cancelCount = d.cancelCount ?? 0;
    }
  }

  cancelCount += 1;

  if (cancelCount >= MARSHRUT_CANCEL_BLOCK_AT) {
    await ref.set({
      cancelCount,
      blockedUntil: admin.firestore.Timestamp.fromMillis(
          now + MARSHRUT_CANCEL_BLOCK_MS),
      warningShown: false,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    return { blocked: true, warning: false };
  }

  if (cancelCount === MARSHRUT_CANCEL_WARN_AT) {
    await ref.set({
      cancelCount,
      blockedUntil: null,
      warningShown: true,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    return {
      blocked: false,
      warning: true,
      remaining: MARSHRUT_CANCEL_BLOCK_AT - cancelCount,
    };
  }

  await ref.set({
    cancelCount,
    blockedUntil: null,
    warningShown: false,
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  return { blocked: false, warning: false };
}

function isValidFingerprintHash(hash) {
  return typeof hash === 'string' && /^[a-f0-9]{64}$/i.test(hash.trim());
}

function deviceBindingBlocked(data) {
  if (!data || !data.isBlocked) return false;
  const until = data.blockedUntil;
  if (!until || typeof until.toDate !== 'function') return true;
  return until.toDate().getTime() > Date.now();
}

/** Peer-transferdan keyin 24s: pul yechish cheklangan. */
function isDeviceTrustLimited(userData) {
  const sec = (userData && userData.security) || {};
  if (String(sec.deviceTrustMode || '') !== 'limited') return false;
  const until = sec.deviceTrustUntil;
  if (!until || typeof until.toDate !== 'function') return true;
  return until.toDate().getTime() > Date.now();
}

async function assertNotDeviceTrustLimited(uid) {
  const id = canonicalUid(uid);
  if (id.length < 12) return;
  const snap = await db.collection('users').doc(id).get();
  if (!snap.exists) return;
  if (!isDeviceTrustLimited(snap.data())) return;
  const until = (snap.data().security || {}).deviceTrustUntil;
  const untilMs = until && typeof until.toDate === 'function'
    ? until.toDate().getTime()
    : 0;
  throw new functions.https.HttpsError(
    'failed-precondition',
    'Yangi qurilma: pul yechish 24 soatga cheklangan. Keyinroq urinib ko\'ring.',
    {
      code: 'device_trust_limited',
      untilMs,
      messages: deviceSecurity.messagesFor('DEVICE_TRUST_LIMITED'),
    },
  );
}

function oldDeviceLabelFromBinding(binding) {
  const fp = (binding && binding.fingerprint) || {};
  const brand = String(fp.brand || fp.Brand || '').trim();
  const model = String(fp.model || fp.Model || '').trim();
  return [brand, model].filter(Boolean).join(' ').slice(0, 80);
}

/**
 * Bog'langan qurilmaga «Бу сизми?» (push + Xabarlar). 3 til: push matni uz_Cyrl, news'da `i18n`.
 * Eski APK (<1.0.22+60) so'rov oynasini ochmaydi — matnda yangilash havolasi bor.
 */
async function notifyDeviceTransferRequest(phone, requestId, newDeviceLabel, meta = {}) {
  const label = String(newDeviceLabel || '').trim();
  const t = deviceSecurity.texts('prompt', {
    label,
    city: String(meta.approxCity || ''),
    at: deviceSecurity.tashkentTime(Date.now()),
  });
  await notifyUserInApp({
    userId: phone,
    title: t.title,
    body: t.body,
    category: 'security',
    source: 'device_transfer',
    dataType: 'device_transfer_request',
    screen: 'device_transfer',
    extraNews: { i18n: t.i18n, requestId: String(requestId || '') },
    extraData: {
      requestId: String(requestId || ''),
      newDeviceLabel: label,
      platform: String(meta.platform || ''),
      approxCity: String(meta.approxCity || ''),
    },
  });
}

async function authUserForPhoneDigits(phone) {
  const digits = canonicalUid(phone);
  const e164 = `+${digits}`;
  try {
    return await admin.auth().getUserByPhoneNumber(e164);
  } catch (e) {
    if (e.code === 'auth/user-not-found') {
      try {
        return await admin.auth().createUser({ phoneNumber: e164 });
      } catch (createErr) {
        if (createErr.code === 'auth/phone-number-already-exists') {
          return admin.auth().getUserByPhoneNumber(e164);
        }
        throw createErr;
      }
    }
    throw e;
  }
}

function sanitizeFingerprintMap(raw) {
  if (!raw || typeof raw !== 'object') return {};
  const out = {};
  for (const [key, value] of Object.entries(raw)) {
    if (typeof key !== 'string' || !key.trim()) continue;
    const s = String(value == null ? '' : value).trim();
    if (s.length > 512) continue;
    out[key] = s;
  }
  return out;
}

async function createPhoneCustomToken(phone) {
  const digits = canonicalUid(phone);
  const e164 = `+${digits}`;
  try {
    const authUser = await authUserForPhoneDigits(digits);
    // phone_number must be a durable custom claim — createCustomToken developer
    // claims alone are dropped on ID token refresh (~1h), and Firestore isOwner()
    // / isAdmin() rely on token.phone_number (same pattern as adminWebSignIn).
    const existing = (authUser.customClaims || {}).phone_number;
    if (existing !== e164) {
      await admin.auth().setCustomUserClaims(authUser.uid, {
        ...(authUser.customClaims || {}),
        phone_number: e164,
      });
    }
    // Махфийлик 2-қисм (эга 2026-12-15): телефон → `ownerUid` харитаси (`users/{телефон}.authUid`, фақат сервер).
    // Фақат йўқ/бошқача бўлса ёзилади; хатоси киришни тўхтатмайди.
    try {
      await ownerUidSvc.recordAuthUid(digits, authUser.uid);
    } catch (e) {
      console.error(JSON.stringify({ module: 'owner_uid', action: 'login_record', result: 'error',
        errorCode: 'AUTH_UID_RECORD_FAILED', userTail: digits.slice(-4) }));
    }
    return await admin.auth().createCustomToken(authUser.uid, {
      phone_number: e164,
    });
  } catch (err) {
    const code = err.errorInfo?.code ?? err.code ?? 'unknown';
    throw new functions.https.HttpsError(
      'internal',
      `Custom token creation failed: ${code}`,
    );
  }
}

/** trusted_device + optional customToken (UI 2-chi CF kutmasin). */
async function trustedDevicePayload(phone, extra = {}) {
  const out = {
    status: 'trusted_device',
    skipSms: true,
    sessionRequired: true,
    ...extra,
  };
  try {
    out.customToken = await createPhoneCustomToken(phone);
    out.sessionRequired = false;
  } catch (e) {
    console.error('trustedDevicePayload token:', e.message || e);
  }
  return out;
}

/**
 * Ega 2026-11-28: `settings/app.deviceBindingAutoApprove` E'TIBORSIZ (false deb qabul qilinadi).
 * Faqat favqulodda kod bayrog'i (`DEVICE_SEC.EMERGENCY_HONOR_AUTO_APPROVE`, redeploy) yoqilsa
 * sozlama yana o'qiladi — imtiyozli (panel rolli) raqamlar uchun HECH QACHON.
 */
async function isDeviceBindingAutoApproveEnabled(privileged) {
  if (deviceSecurity.DEVICE_SEC.EMERGENCY_HONOR_AUTO_APPROVE !== true) return false;
  const snap = await db.collection('settings').doc('app').get();
  return deviceSecurity.shouldHonorAutoApprove({
    settingEnabled: (snap.data() || {}).deviceBindingAutoApprove === true,
    privileged: privileged === true,
  });
}

// Moderatsiya rejimlari — yagona o'quvchi `moderation_modes.js` (standart qiymat registrda).
async function isDatingAutoApproveEnabled() {
  return moderationModes.readModeAuto(db, 'dating');
}

async function isMarketAutoApproveEnabled() {
  return moderationModes.readModeAuto(db, 'market');
}

async function isJobsAutoApproveEnabled() {
  return moderationModes.readModeAuto(db, 'jobs');
}

// ── Qurilma kalitlari (ega 2026-12-06, «розиман» b-band; device_binding_keys.js) ──────────────
// Klient xom hash'i faqat CHEGARADA ishlatiladi: `resolveDevice` uni kalitga aylantiradi. Ichkarida
// har qurilma havolasi `{ key, docId }`: `key` — kanonik kimlik (taqqoslash), `docId` — bog'lanish
// hujjati turgan joy (eski hujjat — xom ID). Yangi yozuvlar doim kalit ID + `keyVersion: 2`.

/**
 * Klient xom hash'i → `{ raw, key, docId, legacy, snap }`. Avval kalit hujjati; o'tish davrida
 * (`settings/device_security.legacyRawKeysAccepted`, standart true) — eski xom ID'li hujjat, faqat u
 * `keyVersion: 2` bo'lmasa (kalitni xom hash sifatida yuborib v2 hujjatga «kirish» yo'q).
 */
async function resolveDevice(rawHash, cfg) {
  const raw = String(rawHash || '').trim().toLowerCase();
  const key = deviceKeys.bindingKeyOf(raw);
  const c = cfg || await deviceSecCfg.get();
  const v2 = await db.collection('device_bindings').doc(key).get();
  if (v2.exists) return { raw, key, docId: key, legacy: false, snap: v2 };
  if (c.legacyRawKeysAccepted) {
    const old = await db.collection('device_bindings').doc(raw).get();
    if (old.exists && !deviceKeys.isV2Doc(old.data())) {
      // Birinchi murojaatda shu qurilmaning eski yozuvlari kalitga ko'chiriladi (bir marta) — keyingi
      // so'rovlar/tasdiqlar faqat kalit bilan ishlaydi. Ko'chirib bo'lmasa — eski hujjat bilan davom.
      try {
        const moved = await upgradeLegacyBinding(raw, key);
        if (moved) return { raw, key, docId: key, legacy: false, snap: moved, upgraded: true };
      } catch (e) {
        console.error(JSON.stringify({ action: 'device_key_upgrade', result: 'error', errorCode: 'DEVICE_KEY_UPGRADE_FAILED', message: String(e && e.message).slice(0, 200) }));
      }
      const fresh = await db.collection('device_bindings').doc(key).get();
      if (fresh.exists) return { raw, key, docId: key, legacy: false, snap: fresh };
      return { raw, key, docId: raw, legacy: true, snap: old };
    }
  }
  return { raw, key, docId: key, legacy: false, snap: v2 };
}

/**
 * Eski qurilma yozuvlarini kalitga ko'chirish (tranzaksiya, idempotent): `device_bindings/{xom}` →
 * `{kalit}` (fingerprint himoyalangan, `keyVersion: 2`), shu qurilmani ko'rsatgan alias → kalit,
 * «битта қурилма — битта шахс» da'vosi (`incentive_device_claims/relative_link_<xom>`) → kalit.
 * Kalit hujjati allaqachon bo'lsa yoki eski hujjat yo'q bo'lsa — hech narsa qilmaydi (null).
 */
async function upgradeLegacyBinding(raw, key) {
  const rawRef = db.collection('device_bindings').doc(raw);
  const keyRef = db.collection('device_bindings').doc(key);
  const claimRawRef = db.collection('incentive_device_claims').doc(`relative_link_${raw}`);
  const claimKeyRef = db.collection('incentive_device_claims').doc(`relative_link_${key}`);
  const now = admin.firestore.FieldValue.serverTimestamp();
  const moved = await db.runTransaction(async (tx) => {
    const [s, k, cr, ck] = await Promise.all([tx.get(rawRef), tx.get(keyRef), tx.get(claimRawRef), tx.get(claimKeyRef)]);
    if (!s.exists || deviceKeys.isV2Doc(s.data()) || k.exists) return false;
    const d = s.data() || {};
    const phone = canonicalUid(d.phone || '');
    const aliasRef = phone.length >= 12 ? db.collection('device_aliases').doc(phone) : null;
    const a = aliasRef ? await tx.get(aliasRef) : null;
    const data = { ...d, deviceFingerprintHash: key, keyVersion: deviceKeys.KEY_VERSION, keyUpgradedAt: now };
    if (d.fingerprint && typeof d.fingerprint === 'object') data.fingerprint = deviceKeys.protectFingerprint(d.fingerprint);
    tx.set(keyRef, data);
    tx.delete(rawRef);
    const ad = a && a.exists ? (a.data() || {}) : null;
    if (ad && !deviceKeys.isV2Doc(ad) && String(ad.deviceFingerprintHash || '').trim().toLowerCase() === raw) {
      tx.set(aliasRef, { deviceFingerprintHash: key, keyVersion: deviceKeys.KEY_VERSION, updatedAt: now }, { merge: true });
    }
    if (cr.exists && !ck.exists) {
      tx.set(claimKeyRef, { ...(cr.data() || {}), keyVersion: deviceKeys.KEY_VERSION });
      tx.delete(claimRawRef);
    }
    return true;
  });
  if (!moved) return null;
  console.log(JSON.stringify({ action: 'device_key_upgrade', result: 'moved', keyPrefix: key.slice(0, 8) }));
  const snap = await keyRef.get();
  return snap.exists ? snap : null;
}

/** `device_aliases/{phone}` → `{ key, docId, legacy, data }` | null (yo'q) | `{ key: '' }` (buzuq). */
async function readAlias(phone, cfg) {
  const snap = await db.collection('device_aliases').doc(phone).get();
  if (!snap.exists) return null;
  const d = snap.data() || {};
  const c = cfg || await deviceSecCfg.get();
  const ref = deviceKeys.refFromStored(d.deviceFingerprintHash, d.keyVersion,
    { legacyAccepted: c.legacyRawKeysAccepted });
  return ref ? { ...ref, data: d } : { key: '', docId: '', legacy: false, data: d };
}

/** Alias ko'rsatgan bog'lanish hujjati ma'lumoti (eski ID, bo'lmasa kalit ID). */
async function aliasBindingData(alias) {
  if (!alias || !alias.key) return null;
  const ids = [...new Set([alias.docId, alias.key].filter(Boolean))];
  for (const id of ids) {
    const s = await db.collection('device_bindings').doc(id).get();
    if (s.exists) return s.data() || {};
  }
  return null;
}

/** Tranzaksiya ichida qurilma bog'lanishini o'qish (eski hujjat bo'lsa — ko'chirish uchun). */
async function readBindingInTx(tx, dev) {
  const keyRef = db.collection('device_bindings').doc(dev.key);
  const keySnap = await tx.get(keyRef);
  let legacyRef = null;
  let legacySnap = null;
  if (!keySnap.exists && dev.docId && dev.docId !== dev.key) {
    const r = db.collection('device_bindings').doc(dev.docId);
    const s = await tx.get(r);
    if (s.exists && !deviceKeys.isV2Doc(s.data())) {
      legacyRef = r;
      legacySnap = s;
    }
  }
  const snap = legacySnap || keySnap;
  return { keyRef, keySnap, legacyRef, legacySnap, exists: snap.exists, data: snap.exists ? (snap.data() || {}) : null };
}

const isDeleteSentinel = (v) => v instanceof admin.firestore.FieldValue
  && v.isEqual(admin.firestore.FieldValue.delete());

/**
 * Tranzaksiya ichida yozish: kalit hujjatiga `patch` (+ `keyVersion: 2`). Eski (xom ID'li) hujjat
 * bo'lsa — uning ma'lumoti (fingerprint himoyalanib) kalit ID'ga ko'chadi, eskisi O'CHADI: xom ID
 * qolmaydi. `patch.fingerprint` (berilsa) saqlangan izga qo'shiladi.
 */
function writeBindingInTx(tx, st, patch) {
  const v2 = { deviceFingerprintHash: st.keyRef.id, keyVersion: deviceKeys.KEY_VERSION };
  if (st.legacyRef) {
    const carried = { ...(st.legacySnap.data() || {}) };
    const fp = {
      ...(carried.fingerprint && typeof carried.fingerprint === 'object' ? carried.fingerprint : {}),
      ...(patch.fingerprint && typeof patch.fingerprint === 'object' ? patch.fingerprint : {}),
    };
    const merged = { ...carried, ...patch, ...v2 };
    if (Object.keys(fp).length) merged.fingerprint = deviceKeys.protectFingerprint(fp);
    for (const k of Object.keys(merged)) if (isDeleteSentinel(merged[k])) delete merged[k];
    tx.set(st.keyRef, merged);
    tx.delete(st.legacyRef);
    return;
  }
  tx.set(st.keyRef, { ...patch, ...v2 }, { merge: true });
}

/**
 * Admin / tasdiq / birinchi bog'lash: telefon ↔ qurilma bog'lanishini yangilash.
 * Har chaqiruv shu tranzaksiyada `device_binding_events`ga yoziladi (audit, ega 2026-11-28).
 * `device` — `{ key, docId }` (`resolveDevice` / saqlangan havola); eski chaqiruv `hash` — kalit deb olinadi.
 * Saqlashda fingerprint sirlari himoyalanadi, eski hujjat kalit ID'ga ko'chadi (2026-12-06).
 * `guard(state)` — ixtiyoriy, tranzaksiya ichida tekshiruv (xato tashlasa hech narsa yozilmaydi).
 */
async function forceDeviceBindingLink({
  device,
  hash,
  phone,
  verifiedMethod,
  fingerprint,
  event,
  guard,
}) {
  const dev = device || { key: hash, docId: hash };
  if (!isValidFingerprintHash(dev.key)) throw new Error('forceDeviceBindingLink: device key');
  const aliasRef = db.collection('device_aliases').doc(phone);
  const now = admin.firestore.FieldValue.serverTimestamp();
  const cfg = await deviceSecCfg.get();
  const storedFp = fingerprint && typeof fingerprint === 'object'
    ? deviceKeys.protectFingerprint(fingerprint)
    : null;

  await db.runTransaction(async (tx) => {
    const st = await readBindingInTx(tx, dev);
    const aliasSnap = await tx.get(aliasRef);
    const aliasData = aliasSnap.exists ? (aliasSnap.data() || {}) : {};
    const prevAlias = aliasSnap.exists
      ? deviceKeys.refFromStored(aliasData.deviceFingerprintHash, aliasData.keyVersion,
        { legacyAccepted: cfg.legacyRawKeysAccepted })
      : null;
    // Oldingi qurilma hujjati: kalit ID'da (ko'chgan) bo'lsa — o'sha, aks holda alias ko'rsatgan ID.
    // O'qish yozuvlardan OLDIN (tranzaksiya qoidasi).
    let prevBindingRef = null;
    let prevIsKey = false;
    if (prevAlias && prevAlias.key !== dev.key) {
      const keyRef = db.collection('device_bindings').doc(prevAlias.key);
      prevIsKey = prevAlias.docId === prevAlias.key || (await tx.get(keyRef)).exists;
      prevBindingRef = prevIsKey ? keyRef : db.collection('device_bindings').doc(prevAlias.docId);
    }
    const prevBoundPhone = st.exists ? canonicalUid(st.data.phone || '') : '';
    if (typeof guard === 'function') {
      guard({ binding: st.data, prevBoundPhone, prevAlias });
    }
    // Yagona himoya nuqtasi (ega 2026-12-01): brauzer raqamning asosiy qurilmasi bo'lmaydi.
    // Barmoq izi berilmagan chaqiruvlar (admin qo'lda bog'lash) — saqlangan izga qaraladi.
    if (deviceSecurity.isWebFingerprint(fingerprint)
        || (st.exists && deviceSecurity.isWebFingerprint(st.data.fingerprint))) {
      throw deviceSecurity.secError(functions, 'failed-precondition', 'WEB_QR_ONLY');
    }
    deviceSec.logEventInTx(tx, {
      action: 'bind',
      ...(event || {}),
      phone,
      method: verifiedMethod || 'admin_manual',
      hash: dev.key,
      prevHash: prevAlias && prevAlias.key !== dev.key ? prevAlias.key : '',
      prevPhone: prevBoundPhone && prevBoundPhone !== phone ? prevBoundPhone : '',
      platform: deviceSecurity.platformOf(fingerprint),
      label: (event && event.label) || deviceSecurity.deviceLabelOf(fingerprint),
    });

    if (prevBindingRef) {
      tx.set(prevBindingRef, {
        phone: '',
        previousPhone: phone,
        unboundAt: now,
        updatedAt: now,
        // Kalit ID'dagi hujjat doim v2 belgili (migratsiya uni «eski» deb qayta ko'chirmasin).
        ...(prevIsKey ? { deviceFingerprintHash: prevAlias.key, keyVersion: deviceKeys.KEY_VERSION } : {}),
      }, { merge: true });
    }

    if (st.exists) {
      const oldPhone = canonicalUid(st.data.phone || '');
      if (oldPhone && oldPhone !== phone) {
        tx.delete(db.collection('device_aliases').doc(oldPhone));
      }
    }

    writeBindingInTx(tx, st, {
      phone,
      firstRegisteredAt: st.exists ? (st.data.firstRegisteredAt || now) : now,
      lastSeenAt: now,
      failedAttempts: 0,
      isBlocked: false,
      blockedUntil: admin.firestore.FieldValue.delete(),
      verifiedMethod: verifiedMethod || 'admin_manual',
      ...(storedFp ? { fingerprint: storedFp } : {}),
      adminApprovedAt: now,
      updatedAt: now,
    });

    tx.set(aliasRef, {
      phone,
      deviceFingerprintHash: dev.key,
      keyVersion: deviceKeys.KEY_VERSION,
      updatedAt: now,
    }, { merge: true });
  });
}

function digits(v) {
  return String(v || '').replace(/[^\d]/g, '');
}

/** Firebase Phone Auth token'dan telefon raqamini digits formatida olish.
 *  token.phone_number = '+998901234567' → '998901234567'
 */
function callerPhone(context) {
  const raw = (context && context.auth && context.auth.token
    ? context.auth.token.phone_number || ''
    : '');
  return raw.replace(/\D/g, '');
}

/** Callable auth: token phone + Firestore role. Returns canonical uid (998…). */
async function requireCallerRoles(context, roles, deniedMessage) {
  return (await requireCallerRole(context, roles, deniedMessage)).uid;
}

/**
 * requireCallerRoles bilan bir xil tekshiruv, lekin haqiqiy rolni ham qaytaradi: { uid, role }
 * (moliya jurnalida `postedRole` qattiq yozilgan 'finance' o'rniga — ega 2026-12-07).
 */
async function requireCallerRole(context, roles, deniedMessage) {
  if (!context || !context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Authentication required');
  }
  const phone = callerPhone(context);
  const uid = canonicalUid(phone);
  if (!uid || uid.length < 9) {
    throw new functions.https.HttpsError('unauthenticated', 'Phone token required');
  }
  const doc = await db.collection('users').doc(uid).get();
  const role = (doc.data() || {}).role || 'user';
  if (!roles.includes(role)) {
    throw new functions.https.HttpsError(
      'permission-denied',
      deniedMessage || 'Insufficient role',
    );
  }
  return { uid, role };
}

/** Бир xil `users` / `targetUserId` формати (998 + 9 рақам). */
function canonicalUid(v) {
  const d = digits(v);
  if (d.length === 9) return `998${d}`;
  return d;
}

/**
 * E'lon egasining hududi — `users/{uid}` hujjatidan.
 *
 * Bosh sahifadagi 2/3/6-bo'limlar e'lonlarni `districtId` bo'yicha
 * filtrlaydi. Hudud ATAYLAB mijozdan olinmaydi, balki serverda
 * o'qiladi: aks holda foydalanuvchi o'z e'lonini istalgan tumanga
 * "joylashtirib" qo'yishi mumkin edi.
 *
 * Hujjat 9 va 12 raqamli ID bilan yozilgan bo'lishi mumkin — ikkalasi
 * ham tekshiriladi. Hudud topilmasa bo'sh obyekt qaytadi va e'lon
 * hududsiz yoziladi (eski xatti-harakat).
 */
async function ownerGeoStamp(uid) {
  const d = digits(uid);
  if (d.length < 9) return {};
  const ids = new Set([d]);
  if (d.length === 12 && d.startsWith('998')) ids.add(d.slice(3));
  if (d.length === 9) ids.add(`998${d}`);

  for (const id of ids) {
    try {
      const snap = await db.collection('users').doc(id).get();
      if (!snap.exists) continue;
      const u = snap.data() || {};
      const districtId = String(u.districtId || '').trim();
      if (!districtId) continue;
      const regionId = String(u.regionId || '').trim();
      return regionId ? { districtId, regionId } : { districtId };
    } catch (e) {
      console.error('ownerGeoStamp', id, e.message || e);
    }
  }
  return {};
}

/**
 * Home bottom badge — denormalized counters (client watches 2 docs, not 6–8 news streams).
 * - Broadcast: increment config/home_news_badge.broadcastSeq
 * - Personal (dialog/order): increment users/{uid}.homeBadgePersonal
 */
async function bumpHomeNewsBadge(newsData) {
  const d = newsData || {};
  const target = canonicalUid(d.targetUserId || '');
  const source = String(d.source || '').trim();
  const category = String(d.category || '').trim();
  const isOrder =
    source === 'order_status' ||
    source === 'order_placed' ||
    category === 'order';
  const isPersonal = target.length >= 9;
  const isBroadcast =
    !isOrder &&
    !isPersonal &&
    (source === '' || source === 'admin_compose' || source === 'broadcast');

  if (isBroadcast) {
    await db.collection('config').doc('home_news_badge').set({
      broadcastSeq: admin.firestore.FieldValue.increment(1),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
    return;
  }
  if (isPersonal) {
    await db.collection('users').doc(target).set({
      homeBadgePersonal: admin.firestore.FieldValue.increment(1),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
  }
}

/**
 * Админ номи билан мижоз чатига (support_chats).
 * `systemOrder: true` (стандарт) — буюртма хабари: push `admin_news` орқали
 * алоҳида кетади, шунинг учун `onSupportChatMessageCreate` такрор push
 * юбормайди. Админнинг қўлда ёзган жавоби `systemOrder: false` билан
 * ёзилади — акс ҳолда мижозга ҳеч қандай билдиришнома бормасди.
 */
async function appendSystemSupportChatMessage(userDigits, text, { systemOrder = true } = {}) {
  const d = digits(userDigits);
  if (!d || d.length < 9) return;
  const t = String(text || '').trim();
  if (!t) return;
  const chatRef = db.collection('support_chats').doc(d);
  const msgRef = chatRef.collection('messages').doc();
  const batch = db.batch();
  batch.set(chatRef, {
    userPhone: d,
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    lastMessage: t.slice(0, 200),
    lastFromAdmin: true,
  }, { merge: true });
  batch.set(msgRef, {
    text: t,
    fromAdmin: true,
    fromPhone: '',
    fromName: 'Админ',
    sender: 'admin',
    systemOrder: systemOrder === true,
    read: false,
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  await batch.commit();
}

/** Мижозга admin_news + FCM (буюртма, эълон, сотиш, тасдиқ). */
async function notifyUserInApp({
  userId,
  title,
  body,
  category = 'info',
  source = 'system',
  dataType = 'general',
  screen = 'news',
  tab = '',
  extraNews = {},
  extraData = {},
  channelId = '',
  // Детерминистик ID берилса — ҳужжат ТЎЛИҚ алмаштирилади («Хабарлар»да фақат охирги эслатма; эга 2026-11-28).
  newsDocId = '',
  // true — фақат «Хабарлар»га ёзилади, FCM push юборилмайди (оилавий хабар push'и ўчирилган — S5, эга 2026-12-24 §17а-4).
  skipPush = false,
}) {
  const uid = canonicalUid(userId);
  if (uid.length < 9) return;
  const t = String(title || '').trim();
  const b = String(body || '').trim();
  if (!t) return;

  const newsData = {
    title: t,
    body: b || t,
    category,
    audience: 'user',
    targetUserId: uid,
    source,
    priority: 7,
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    ...extraNews,
    // Push шу ерда юборилади (пастда) — `onAdminNewsCreate` қайта
    // юбормасин. Аввал манбаси ADMIN_NEWS_SKIP_PUSH_SOURCES да йўқ
    // хабарлар (курьер етиб келди, тўлов чеки, ресторан, ҳамён…) мижозга
    // ИККИ марта борарди, иккинчиси нотўғри экранга (`news`) очиларди.
    pushDirect: true,
  };
  if (newsDocId) {
    // Алмаштиришда `onAdminNewsCreate` ишламайди (фақат onCreate) — badge'ни шу ерда оширамиз.
    const { existed } = await adminNewsLatest.replaceLatestNews(db, newsDocId, newsData);
    if (existed) {
      await bumpHomeNewsBadge(newsData).catch((err) => {
        console.error('notifyUserInApp bumpHomeNewsBadge:', err.message || err);
      });
    }
  } else {
    await db.collection('admin_news').add(newsData);
  }

  if (skipPush) return;
  const userDoc = await db.collection('users').doc(uid).get();
  const token = userDoc.data()?.fcmToken;
  if (!token) return;

  try {
    await admin.messaging().send({
      token,
      notification: {
        title: t.startsWith('📢') ? t : `📢 ${t}`,
        body: b.slice(0, 120) || t,
      },
      data: {
        type: dataType,
        screen,
        ...(tab ? { tab } : {}),
        ...extraData,
      },
      android: {
        priority: 'high',
        ...(channelId
          ? { notification: { channelId, sound: 'incoming_ring' } }
          : {}),
      },
    });
  } catch (e) {
    console.error('notifyUserInApp FCM:', e.message || e);
    await fcmCleanup.afterSendError(e, { token, refs: [userDoc.ref], source: 'notifyUserInApp' });
  }
}

/** Мижозга қўнғироқли «курьер етиб келди» огоҳлантириши (барча курьер модуллари). */
async function notifyCourierArrivedToCustomer(customerPhone, extraData = {}) {
  const phone = canonicalUid(customerPhone || '');
  if (!phone || phone.length < 9) return;
  await notifyUserInApp({
    userId: phone,
    title: '🔔 Курьер етиб келди',
    body: 'Курьер манзилингизга етиб келди. Илтимос, кутиб олинг.',
    category: 'order',
    source: 'courier_arrived',
    dataType: 'courier_arrived',
    screen: 'orders',
    // `orderId` — иловадаги «Буюртма» лентасида шу буюртма тарихига
    // қўшилади (аввал йўқ эди: хабар лентада кўринмас, лекин badge'да
    // саналарди).
    extraNews: extraData.orderId ? { orderId: String(extraData.orderId) } : {},
    extraData: { ring: '1', ...extraData },
    channelId: 'courier_arrival_alarm',
  });
}

/** «AVA Супермаркет» (`type: platform`, `subtype: supermarket`, эга 2026-11-21) — хабарлардаги ном, 3 тил. */
const SUPERMARKET_LABELS = Object.freeze({ uz_Cyrl: 'AVA Супермаркет', uz_Latn: 'AVA Supermarket', ru: 'AVA Супермаркет' });
const isSupermarketOrder = (order) => String((order && order.type) || '') === 'platform' && String((order && order.subtype) || '') === 'supermarket';

/** Буюртма тури — мижоз хабари матни учун (`orders.type`; супермаркет — `subtype`). */
function orderTypeLabel(type, subtype) {
  if (String(type || '') === 'platform' && String(subtype || '') === 'supermarket') return SUPERMARKET_LABELS.uz_Cyrl;
  switch (String(type || '')) {
    case 'platform': return 'Улгуржи бозор';
    default: return 'Нон';
  }
}

/**
 * Ҳамён тарихи (`wallet_ledger.module`) — буюртма туридан, ягона манба.
 * Аввал уч жойда алоҳида ёзилган эди: бекор қилишда нон бўлмаган ҳар
 * қандай буюртма (Улгуржи ҳам) `food`, курьер тўловида эса `bread` деб
 * ёзиларди. Эски тарих ёзувлари (`food`) ўзгармайди — клиент уни «Taom»
 * деб кўрсатади.
 */
function ledgerModuleOfOrder(type) {
  return String(type || '').trim() || 'bread';
}

/**
 * Буюртма статус хабарини БИР МАРТА ёзади: ҳужжат ID детерминистик,
 * `create()` — триггер қайта етказилса (at-least-once) иккинчи хабар ва
 * иккинчи push бўлмайди. `false` — аллақачон ёзилган.
 */
async function createOrderNewsOnce(newsId, data) {
  try {
    await db.collection('admin_news').doc(newsId).create(data);
    return true;
  } catch (e) {
    if (e && (e.code === 6 || /already exists/i.test(String(e.message || '')))) {
      console.log(JSON.stringify({ action: 'orderNews', newsId, result: 'duplicate_skipped' }));
      return false;
    }
    throw e;
  }
}

async function getOrderFlowMode(field, defaultValue = 'manual') {
  try {
    const snap = await db.collection('settings').doc('app').get();
    const v = snap.data()?.[field];
    return v === 'auto' ? 'auto' : defaultValue;
  } catch (_) {
    return defaultValue;
  }
}

/**
 * Буюртма авто-ўтишлари (settings/app `orderAcceptMode` / `orderReadyMode` = auto) — админ доскасидаги «Қабул» /
 * «Тайёр» тугмасини тизим босгандек. Калит — мақсад ҳолат, қиймат — кутилган ЖОРИЙ (манба) ҳолат.
 * AVA-003 (аудит 2026-12-06, эга «тузат»).
 */
const AUTO_ORDER_STATUS_SOURCE = Object.freeze({ accepted: 'new', ready: 'accepted' });

/**
 * Авто-ўтишни рад этиш сабаби (diagnostic code) ёки null. `od` — транзакцияда ҚАЙТА ўқилган жорий буюртма.
 * Ўтиш `ADMIN_ORDER_TRANSITIONS` (orders учун ягона сервер ўтиш жадвали) рухсат берганидан ташқари бўлмайди.
 * `status` йўқ — аввалги қоидадек `new` ҳисобланади.
 */
function autoOrderStatusSkipReason(od, to) {
  const from = AUTO_ORDER_STATUS_SOURCE[to];
  if (!from || !(ADMIN_ORDER_TRANSITIONS[from] || []).includes(to)) return 'ORDER_TRANSITION_NOT_ALLOWED';
  if (String((od && od.status) || 'new') !== from) return 'ORDER_STATUS_CHANGED';
  return null;
}

/**
 * Авто-ўтишни транзакцияда қўллайди: ҳужжат қайта ўқилади ва жорий ҳолат ҳали кутилган манба бўлсагина
 * `buildOrderStatusPatch(to)` ёзилади. Аввал триггер snapshot'ига (create / change.after) қараб ёзиларди: мижоз
 * триггердан олдин бекор қилса ёки триггер қайта етказилса, бекор қилинган буюртма `accepted` → `ready` бўлиб
 * курьерга чиқарди. Такрорий чақирув ёзувсиз ўтади (идемпотент); ўтказилмаса — structured skip log.
 * @returns {Promise<{moved: boolean, reason?: string, current?: string}>}
 */
async function applyAutoOrderStatus(ref, to, action) {
  const startedAt = Date.now();
  const out = await db.runTransaction(async (t) => {
    const snap = await t.get(ref);
    if (!snap.exists) return { moved: false, reason: 'ORDER_NOT_FOUND' };
    const od = snap.data() || {};
    const reason = autoOrderStatusSkipReason(od, to);
    if (reason) return { moved: false, reason, current: String(od.status || '') };
    t.update(ref, buildOrderStatusPatch(to));
    return { moved: true };
  });
  console.log(JSON.stringify({
    action, orderId: ref.id, to, result: out.moved ? 'moved' : 'skipped',
    ...(out.moved ? {} : { reason: out.reason, current: out.current }),
    duration: Date.now() - startedAt,
  }));
  return out;
}

const notifI18n = require('./notif_i18n');
const { tokenOk } = require('./courier_push');

/**
 * AVA дўкони (`type: platform`) курьер босқичи хабари калити (эга 2026-11-07), бошқа ҳолат — `null`.
 * `ready` — «курьерни кутмоқда»; `in_delivery` — «курьерга топширилди» + кузатиш ҳаволаси.
 */
function platformCourierStepKey(orderType, status) {
  if (String(orderType || '') !== 'platform') return null;
  if (status === 'ready') return 'platform_order_awaiting_courier';
  if (status === 'in_delivery') return 'platform_order_handed_courier';
  return null;
}

/** №: ҳужжат ID'сининг охирги 6 белгиси (ягона рақам майдони йўқ). */
function shortOrderNo(orderId) {
  return String(orderId || '').slice(-6).toUpperCase();
}

/**
 * Сотувчи томони — AVA дўкони ходимлари (admin/superadmin/dispatcher, `onOrderCreate` билан бир хил).
 * Кузатиш ҳаволаси фақат панел ходимларига: `order_courier_live` ни rules бўйича `isOpsAdmin()` (admin/superadmin/dispatcher) ўқийди.
 * Хабар ҳар бирига ўз тилида; best-effort (хато буюртма оқимини тўхтатмайди).
 */
async function notifyPlatformStaff(orderId, order, status) {
  const handed = status === 'in_delivery';
  try {
    const snap = await db.collection('users')
      .where('role', 'in', ['admin', 'superadmin', 'dispatcher'])
      .get();
    const amount = new Intl.NumberFormat('uz-UZ').format(Math.round(Number(order.total) || 0));
    const params = { no: shortOrderNo(orderId), amount };
    const messages = [];
    const targets = []; // messages[i] ↔ targets[i] — ўлик токенни тозалаш учун (эга 2026-12-14)
    for (const d of snap.docs) {
      const u = d.data() || {};
      const token = u.fcmToken;
      if (typeof token !== 'string' || token.length <= 10) continue;
      targets.push({ token, refs: [d.ref] });
      const isAdminRole = u.role === 'admin' || u.role === 'superadmin';
      const key = !handed ? 'platform_seller_awaiting_courier'
        : (isAdminRole ? 'platform_seller_handed_courier' : 'platform_seller_handed_courier_nolink');
      const lang = notifI18n.normalizeLang(u.appLang);
      const labels = isSupermarketOrder(order) ? SUPERMARKET_LABELS : COURIER_ORDER_LABELS.platform;
      const m = notifI18n.render(key, lang, { ...params, label: labels[lang] || labels.uz_Cyrl });
      messages.push({
        token,
        notification: { title: m.title, body: m.body },
        data: handed && isAdminRole
          ? { type: 'order', status, screen: 'courier_tracking', orderId: String(orderId) }
          : { type: 'new_order', status, orderId: String(orderId), orderType: 'platform' },
        android: { priority: 'high' },
      });
    }
    if (messages.length) {
      await fcmCleanup.afterSendEach(await admin.messaging().sendEach(messages), targets, { source: 'platformStaffNotify' });
    }
    console.log(JSON.stringify({ action: 'platformStaffNotify', orderId, status, result: 'ok', recipients: messages.length }));
  } catch (e) {
    console.error(JSON.stringify({ action: 'platformStaffNotify', orderId, status, result: 'failed', errorCode: 'NOTIFY_FAILED', message: String((e && e.message) || e).slice(0, 160) }));
  }
}

/** Курьер хабари учун буюртма тури номи — уч тилда (ички атама йўқ). */
const COURIER_ORDER_LABELS = Object.freeze({
  platform: { uz_Cyrl: 'AVA дўкони', uz_Latn: 'AVA dökoni', ru: 'Магазин AVA' },
  bread: { uz_Cyrl: 'Нон', uz_Latn: 'Non', ru: 'Хлеб' },
});

/**
 * «Тайёр» буюртма → ҳудуддаги ОНЛАЙН курьерларга овозли/вибрацияли push (эга 2026-11-07).
 * «Ҳудуд» — `courierListReadyOrders` билан БИР ХИЛ қоида (D-GEO-3): курьернинг жонли нуқтасидан
 * [COURIER_READY_RADIUS_KM_DEFAULT] км; координатасиз буюртма ёки курьер — чекланмайди. Курьер рўйхатида
 * кўринмайдиган буюртмалар (ресторан, бизнес, олиб кетиш/POS, ўз буюртмаси) — push ҳам йўқ.
 * Онлайн рўйхати `courierPush.onlineCouriers()` (presence ≤120 с + capability + «Туман» тоифаси).
 * Best-effort: хато буюртма оқимини тўхтатмайди. Чақирувчи уни бир марта чақиради (news gate).
 */
/**
 * Курьер учун буюртманинг «бошланиш» нуқтаси (эга 2026-12-03): ҳамкор/деҳқон олиш жойи бўлса — БИРИНЧИ олиш нуқтаси
 * (курьер аввал ўша ерга боради), акс ҳолда буюртма (харидор) нуқтаси. Push ва `courierListReadyOrders` — БИР ХИЛ қоида.
 */
function orderCourierOrigin(od) {
  const p = Array.isArray(od && od.smPickups) ? od.smPickups.find((x) => x && Number.isFinite(Number(x.lat)) && Number.isFinite(Number(x.lng))) : null;
  if (p) return { lat: Number(p.lat), lng: Number(p.lng) };
  // Эга 2026-12-03: аниқ олиш нуқталари private/sm_pickups'да (харидор кўрмасин); радиус учун ~1 км яхлит нуқта.
  const a = od && od.smOriginApprox;
  if (a && Number.isFinite(Number(a.lat)) && Number.isFinite(Number(a.lng))) return { lat: Number(a.lat), lng: Number(a.lng) };
  return { lat: Number(od && od.lat), lng: Number(od && od.lng) };
}

async function notifyCouriersOrderReady(orderId, order) {
  try {
    const type = String(order.type || 'bread');
    if (type === 'restaurant' || isBusinessOrder(order) || isCourierExcludedFulfillment(order)) return { notified: 0 };
    if ((order.courierId || '').toString().trim()) return { notified: 0 };
    const origin = orderCourierOrigin(order);
    const oLat = origin.lat;
    const oLng = origin.lng;
    const orderGeo = Number.isFinite(oLat) && Number.isFinite(oLng) && !(oLat === 0 && oLng === 0)
      && Math.abs(oLat) <= 90 && Math.abs(oLng) <= 180;
    const radiusM = COURIER_READY_RADIUS_KM_DEFAULT * 1000;
    const candidates = (await courierPush.onlineCouriers())
      .filter((c) => !courierAuth.isOwnOrder(order, c.id))
      .map((c) => ({ ...c, distanceM: orderGeo && c.lat != null && c.lng != null
        ? localTaxiGeo.haversineMeters(c.lat, c.lng, oLat, oLng) : null }))
      .filter((c) => c.distanceM == null || c.distanceM <= radiusM);
    const amount = new Intl.NumberFormat('uz-UZ').format(Math.round(Number(order.total) || 0));
    const seen = new Set();
    const messages = [];
    const targets = []; // messages[i] ↔ targets[i] (эга 2026-12-14)
    for (const c of candidates) {
      const token = await courierPush.resolveToken(c.id);
      if (!tokenOk(token) || seen.has(token)) continue;
      seen.add(token);
      targets.push({ token, refs: courierPush.tokenRefs(c.id) });
      const lang = await notifI18n.langOfPhone(db, c.id);
      const labels = isSupermarketOrder(order) ? SUPERMARKET_LABELS : (COURIER_ORDER_LABELS[type] || COURIER_ORDER_LABELS.bread);
      const km = c.distanceM == null ? '' : ` · ${(c.distanceM / 1000).toFixed(1)} ${lang === 'uz_Latn' ? 'km' : 'км'}`;
      const m = notifI18n.render('courier_new_order', lang, { label: labels[lang] || labels.uz_Cyrl, amount, dist: km });
      messages.push({
        token,
        notification: { title: m.title, body: m.body },
        data: { type: 'courier_new_order', screen: 'courier', orderId: String(orderId) },
        android: {
          priority: 'high',
          // Илова каналини яратади (овоз `incoming_ring` + вибрация); эски APK'да канал йўқ —
          // Android стандарт каналда кўрсатади.
          notification: { channelId: 'courier_new_order', sound: 'incoming_ring', defaultVibrateTimings: false, vibrateTimingsMillis: [0, 800, 400, 800, 400, 1200] },
        },
        apns: { payload: { aps: { sound: 'default' } } },
      });
    }
    if (messages.length) {
      await fcmCleanup.afterSendEach(await admin.messaging().sendEach(messages), targets, { source: 'courierNewOrderPush' });
    }
    console.log(JSON.stringify({ action: 'courierNewOrderPush', orderId, type, candidates: candidates.length, result: 'ok', notified: messages.length }));
    return { notified: messages.length };
  } catch (e) {
    console.error(JSON.stringify({ action: 'courierNewOrderPush', orderId, result: 'failed', errorCode: 'COURIER_PUSH_FAILED', message: String((e && e.message) || e).slice(0, 160) }));
    return { notified: 0 };
  }
}

// Буюртма статуси ўзгарганда
exports.onOrderUpdate = functions.runWith(fnCaps.trigger()).firestore
  .document('orders/{orderId}')
  .onUpdate(async (change, context) => {
    const before = change.before.data();
    const after  = change.after.data();
    if (before.status === after.status) return;
    // Restoran buyurtmasi: xabarlar va o'tishlar `restaurant_orders.js` da
    // (auto `ready` ham qo'llanmaydi — restoran o'zi «Tayyor» deydi).
    if (String(after.type || '') === 'restaurant') return;
    // Бизнес буюртмаси ҳам: хабарлар ва ўтишлар `business_orders.js` да (авто `ready` йўқ).
    if (isBusinessOrder(after)) return;

    const afterStatus = after.status === 'courier' ? 'in_delivery' : after.status;
    if (
      before.status !== 'accepted' &&
      afterStatus === 'accepted'
    ) {
      const readyMode = await getOrderFlowMode('orderReadyMode');
      if (readyMode === 'auto') {
        // AVA-003: `change.after` эскирган бўлиши мумкин — жорий ҳолат транзакцияда текширилади. Ўтказилмаса
        // ҳам «қабул қилинди» хабари йўқ (авто режимда аввал ҳам йўқ эди): буюртма энди бошқа ҳолатда,
        // ўша ўзгаришнинг ўз триггери ўз хабарини юборади.
        await applyAutoOrderStatus(change.after.ref, 'ready', 'orderAutoReady');
        return;
      }
    }

    const uid = canonicalUid(after.userPhone || after.phone || '');
    if (!uid || uid.length < 9) {
      console.warn('onOrderUpdate: userPhone topilmadi', change.after.id);
      return;
    }

    const user = await admin.firestore().collection('users').doc(uid).get();
    const token = user.data()?.fcmToken;

    const status = after.status === 'courier' ? 'in_delivery' : after.status;

    let title = '', body = '';
    switch (status) {
      case 'accepted':
        title = '✅ Буюртмангиз қабул қилинди!';
        body  = `🕐 ${after.deliveryTime || 'Яқин орада'}`;
        break;
      case 'rejected':
        title = '❌ Буюртмангиз рад этилди';
        body  = after.rejectReason || '';
        break;
      case 'ready':
        title = '🟠 Буюртмангиз тайёр!';
        body  = 'Жўнатишни кутинг';
        break;
      case 'in_delivery':
        title = '🚚 Буюртмангиз йўлда!';
        body  = 'Курьер етказилмоқда';
        break;
      case 'delivered':
        if (before.paymentStatus !== 'paid' && after.paymentStatus === 'paid') {
          return;
        }
        title = '🟢 Буюртма етказилди!';
        body  = 'Раҳмат!';
        break;
      case 'cancelled':
        title = '❌ Буюртма бекор қилинди';
        body  = after.cancelReason || after.rejectReason || '';
        break;
      default: return;
    }

    const orderType = after.type || 'bread';
    const typeLabel = orderTypeLabel(orderType, after.subtype);
    // AVA дўкони (эга 2026-11-07): «курьерни кутмоқда» / «курьерга топширилди» + кузатиш ҳаволаси,
    // мижоз тилида (3 тил). Курьер олганда икки йўл ҳам `status: in_delivery` + `courier_picked` ёзади.
    const platformKey = platformCourierStepKey(orderType, status);
    const tracking = platformKey === 'platform_order_handed_courier';
    if (platformKey) {
      const lang = await notifI18n.langOfPhone(db, uid);
      const m = notifI18n.render(platformKey, lang, {});
      title = m.title;
      body = m.body;
    }
    const newsBody = platformKey ? body : [body, typeLabel].filter(Boolean).join('\n');
    // Битта ўтиш (event) — битта хабар. eventId бўлмаса (эски runtime) —
    // аввалгидек тасодифий ID.
    const eventId = String((context && context.eventId) || '');
    const newsId = eventId
      ? `order_status_${change.after.id}_${eventId.replace(/[^A-Za-z0-9_-]/g, '')}`
      : db.collection('admin_news').doc().id;
    const created = await createOrderNewsOnce(newsId, {
      title,
      body: newsBody,
      category: 'order',
      audience: 'user',
      targetUserId: uid,
      source: 'order_status',
      orderId: change.after.id,
      orderStatus: status,
      orderType,
      // Илова «Хабарлар»да шу қаторни босганда курьерни кузатиш экранини очади.
      ...(tracking ? { trackOrderId: change.after.id } : {}),
      priority: 8,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    if (!created) return;

    // Сотувчи (AVA дўкони — админ/диспетчерлар; эга 2026-11-07, `onOrderCreate` билан бир хил қабул қилувчилар).
    // Хабар бир марта ёзилгандан кейингина (триггер такрорида push қайта кетмайди).
    if (platformKey) await notifyPlatformStaff(change.after.id, after, status);
    // Ҳудуддаги онлайн курьерларга «янги буюртма» (овоз + вибрация) — фақат «тайёр» ўтишида, бир марта.
    if (status === 'ready') await notifyCouriersOrderReady(change.after.id, after);

    const fcmTitle = `📢 ${title}`;
    const fcmBody = body || typeLabel;

    if (token) {
      try {
        await admin.messaging().send({
          token,
          notification: { title: fcmTitle, body: fcmBody },
          data: tracking
            ? { type: 'order', status, screen: 'courier_tracking', orderId: change.after.id }
            : { type: 'order', status, screen: 'news', tab: 'orders' },
          android: { priority: 'high' },
        });
      } catch (e) {
        // Хабар лентада бор; эскирган token push'ни йиқади — функция хато
        // бермасин.
        console.error('onOrderUpdate FCM:', change.after.id, e.message || e);
        await fcmCleanup.afterSendError(e, { token, refs: [user.ref], source: 'onOrderUpdate' });
      }
    }
  });

function formatOrderReceiptBody(order) {
  const lines = [];
  const items = order.items || [];
  const fmt = new Intl.NumberFormat('uz-UZ');
  for (let i = 0; i < items.length; i += 1) {
    const it = items[i] || {};
    const name = String(it.name || '?');
    const count = it.count || 1;
    const qty = it.qty;
    const unit = String(it.unit || '').trim();
    if (qty != null && Number(qty) > 0) {
      lines.push(`• ${name}: ${qty}${unit ? ` ${unit}` : ''}`);
    } else {
      lines.push(`• ${name} × ${count}`);
    }
  }
  const extras = order.extras || [];
  for (let j = 0; j < extras.length; j += 1) {
    const ex = extras[j] || {};
    const name = String(ex.name || '').trim();
    if (!name) continue;
    const count = ex.count;
    const unit = String(ex.unit || '').trim();
    const total = ex.total;
    if (count != null && Number(count) > 0) {
      const price = total != null ? ` = ${fmt.format(Math.round(Number(total)))} сўм` : '';
      lines.push(`• ${name}: ${count}${unit ? ` ${unit}` : ''}${price}`);
    } else {
      lines.push(`• ${name}`);
    }
  }
  if (lines.length === 0) lines.push('• (маҳсулот йўқ)');
  lines.push(`Жами: ${fmt.format(order.total || 0)} сўм`);
  const bal = parseInt(String(order.balanceApplied || 0), 10);
  if (bal > 0) lines.push(`Кошелёкдан: ${fmt.format(bal)} сўм`);
  const cashDue = parseInt(String(order.cashDue || 0), 10);
  if (cashDue > 0) lines.push(`Нақд тўлов: ${fmt.format(cashDue)} сўм`);
  const cashPaid = parseInt(String(order.cashPaid || 0), 10);
  if (cashPaid > 0 && cashPaid !== cashDue) {
    lines.push(`Берилган нақд: ${fmt.format(cashPaid)} сўм`);
  }
  if (order.address) lines.push(`📍 ${order.address}`);
  return lines.join('\n');
}

// Янги буюртма — админ FCM + мижоз «Буюртма» чеки
exports.onOrderCreate = functions.runWith(fnCaps.trigger()).firestore
  .document('orders/{orderId}')
  .onCreate(async (snap) => {
    const order = snap.data() || {};
    const orderType = order.type || 'bread';
    // Restoran buyurtmasi: restoran a'zolariga push `placeRestaurantOrder`
    // da; «pickup → barcha seller» yo'li unga tegishli emas.
    if (String(orderType) === 'restaurant') return;
    // Бизнес буюртмаси: сотувчига push `placeBusinessOrder` да; «Non» чеки/админ FCM унга тегишли эмас.
    if (isBusinessOrder(order)) return;
    const total = order.total || 0;
    const fmt = new Intl.NumberFormat('uz-UZ').format(total);
    const emoji = isSupermarketOrder(order) ? 'AVA Supermarket' : (orderType === 'platform' ? 'Ulgurji' : 'Non');
    const title = `Yangi ${emoji} buyurtmasi`;
    const body = `${fmt} sum - ${order.userName || order.userPhone || '-'}`;

    const adminSnap = await db.collection('users')
      .where('role', 'in', ['admin', 'superadmin', 'dispatcher'])
      .get();

    // { token, refs } — ўлик токенни тозалаш учун (эга 2026-12-14).
    const adminTargets = adminSnap.docs
      .map((d) => ({ token: d.data().fcmToken, refs: [d.ref] }))
      .filter(({ token: t }) => typeof t === 'string' && t.length > 10);

    if (adminTargets.length > 0) {
      const messages = adminTargets.map(({ token }) => ({
        token,
        notification: { title, body },
        data: { type: 'new_order', orderId: snap.id, orderType: String(orderType) },
        android: { priority: 'high' },
      }));
      try {
        await fcmCleanup.afterSendEach(await admin.messaging().sendEach(messages), adminTargets, { source: 'onOrderCreateAdmins' });
      } catch (e) {
        console.error('onOrderCreate admin FCM xato:', e);
      }
    }

    // Pickup → sotuvchi POS (Tezkor emas, navbat).
    if (String(order.fulfillmentMode || '') === 'pickup') {
      try {
        const sellerSnap = await db.collection('users')
          .where('role', '==', 'seller')
          .get();
        const sellerTargets = sellerSnap.docs
          .map((d) => ({ token: d.data().fcmToken, refs: [d.ref] }))
          .filter(({ token: t }) => typeof t === 'string' && t.length > 10);
        const sellerMsgs = sellerTargets
          .map(({ token }) => ({
            token,
            notification: {
              title: '🛒 Yangi olib ketish',
              body: `${fmt} so'm · ${order.userName || order.userPhone || '-'}`,
            },
            data: {
              type: 'seller_pickup',
              screen: 'seller_pos',
              orderId: snap.id,
              orderType: String(orderType),
            },
            android: { priority: 'high' },
          }));
        if (sellerMsgs.length > 0) {
          await fcmCleanup.afterSendEach(await admin.messaging().sendEach(sellerMsgs), sellerTargets, { source: 'onOrderCreateSellerPickup' });
        }
      } catch (e) {
        console.error('onOrderCreate seller pickup FCM xato:', e);
      }
    }

    const uid = canonicalUid(order.userPhone || order.phone || '');
    if (uid.length >= 9) {
      const typeLabel = orderTypeLabel(orderType, order.subtype);
      const receipt = formatOrderReceiptBody(order);
      try {
        // Буюртмага битта чек: триггер қайта етказилса иккинчиси ёзилмайди.
        const created = await createOrderNewsOnce(`order_placed_${snap.id}`, {
          title: '📋 Буюртма юборилди',
          body: `${receipt}\n${typeLabel}`,
          category: 'order',
          audience: 'user',
          targetUserId: uid,
          source: 'order_placed',
          orderId: snap.id,
          orderStatus: 'new',
          orderType,
          priority: 9,
          createdAt: admin.firestore.FieldValue.serverTimestamp(),
        });
        const userDoc = created ? await db.collection('users').doc(uid).get() : null;
        const token = userDoc ? userDoc.data()?.fcmToken : null;
        if (token) {
          await admin.messaging().send({
            token,
            notification: {
              title: '📋 Буюртма юборилди',
              body: `${fmt} сўм · ${typeLabel}`,
            },
            data: { type: 'order', status: 'new', screen: 'news', tab: 'orders' },
            android: { priority: 'high' },
          }).catch(async (e) => {
            await fcmCleanup.afterSendError(e, { token, refs: [userDoc.ref], source: 'onOrderCreateUser' });
            throw e; // аввалгидек пастдаги catch логга ёзади
          });
        }
      } catch (e) {
        console.error('onOrderCreate user news xato:', e);
      }
    }

    try {
      const userPhone = String(order.userPhone || order.phone || '');
      const uid9 = userUid(userPhone);
      const uid12 = canonicalUid(userPhone);
      let userRef = db.collection('users').doc(uid12);
      let userSnap = await userRef.get();
      if (!userSnap.exists && uid9 !== uid12) {
        userRef = db.collection('users').doc(uid9);
        userSnap = await userRef.get();
      }
      if (userSnap.exists) {
        const userData = userSnap.data() || {};
        const userAddr = userData.address;
        const patch = {};

        const orderMfy = String(order.mfy || '').trim();
        if (!orderMfy && userAddr && typeof userAddr === 'object') {
          const profileMfy = String(userAddr.mfy || '').trim();
          if (profileMfy) patch.mfy = profileMfy;
        }

        const orderLat = order.lat != null && order.lat !== ''
          ? Number(order.lat)
          : null;
        const orderLng = order.lng != null && order.lng !== ''
          ? Number(order.lng)
          : null;
        const hasOrderCoords = orderLat != null && orderLng != null
          && Number.isFinite(orderLat) && Number.isFinite(orderLng)
          && (Math.abs(orderLat) > 1e-6 || Math.abs(orderLng) > 1e-6);

        if (!hasOrderCoords && userAddr && typeof userAddr === 'object') {
          const lat = userAddr.lat != null ? Number(userAddr.lat) : null;
          const lng = userAddr.lng != null ? Number(userAddr.lng) : null;
          if (
            lat != null && lng != null &&
            Number.isFinite(lat) && Number.isFinite(lng) &&
            (Math.abs(lat) > 1e-6 || Math.abs(lng) > 1e-6)
          ) {
            patch.lat = lat;
            patch.lng = lng;
          }
        }

        if (Object.keys(patch).length > 0) {
          await snap.ref.update(patch);
        }
      }
    } catch (e) {
      console.error('onOrderCreate denormalize address xato:', e);
    }

    try {
      const acceptMode = await getOrderFlowMode('orderAcceptMode');
      // AVA-003: create snapshot фақат дастлабки филтр; ёзишдан олдин жорий ҳолат транзакцияда қайта текширилади.
      if (acceptMode === 'auto' && String(order.status || 'new') === 'new') {
        await applyAutoOrderStatus(snap.ref, 'accepted', 'orderAutoAccept');
      }
    } catch (e) {
      console.error(JSON.stringify({
        action: 'orderAutoAccept', orderId: snap.id, result: 'failed', errorCode: 'ORDER_AUTO_ACCEPT_FAILED',
        message: String((e && e.message) || e).slice(0, 160),
      }));
    }

    return null;
  });

/**
 * Вақт белгиси майдони ўзгардими (Firestore `Timestamp`, `Date`, сон ёки
 * йўқ). `String(Timestamp)` доим "[object Object]" беради — шунинг учун
 * аввалги `String(a) !== String(b)` солиштирувлари иккала томонда
 * қиймат бўлганда ҲЕЧ ҚАЧОН ўзгариш кўрмасди.
 */
function tsChanged(a, b) {
  const ms = (v) => {
    if (v == null || v === '') return null;
    if (typeof v.toMillis === 'function') return v.toMillis();
    if (v instanceof Date) return v.getTime();
    const n = Number(v);
    return Number.isFinite(n) ? n : String(v);
  };
  return ms(a) !== ms(b);
}

// Эълон модерацияси — статус ўзгарса муаллифга хабар
// Jobs: authorPhone; Onlayn BOZOR (cheap_product): ownerId
exports.onAdUpdate = functions.runWith(fnCaps.trigger()).firestore
  .document('ads/{adId}')
  .onUpdate(async (change) => {
    const before = change.before.data() || {};
    const after = change.after.data() || {};

    // ИШ ЭЪЛОН: эгаси ТАСДИҚЛАНГАН эълон матнини ўзгартирса
    // (`JobsRepository.updateAdByOwner` — rules `adOwnerPatchOk`) ва
    // авто-тасдиқ ўчиқ бўлса — эълон қайта модерацияга (`pending`). Аввал у
    // `active` қолиб, кўрилмаган янги матн дарҳол лентага чиқарди. Эга
    // таҳрири `moderatedAt`ни ўзгартирмайди; админ таҳрири (CF/rules)
    // доим ўзгартиради — шу билан ажратилади. Кўчмас мулк бунини аллақачон
    // қилади (`realty.js`).
    if (String(after.type || '') !== 'cheap_product'
        && before.status === 'active' && after.status === 'active') {
      const contentKeys = ['text', 'title', 'priceText', 'isUrgent', 'type'];
      const contentChanged = contentKeys.some(
          (k) => JSON.stringify(before[k] ?? null) !== JSON.stringify(after[k] ?? null));
      const moderatedChanged = tsChanged(before.moderatedAt, after.moderatedAt);
      if (contentChanged && !moderatedChanged && !(await isJobsAutoApproveEnabled())) {
        await change.after.ref.update({
          status: 'pending',
          moderationReason: 'owner_edit',
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        });
        return null;
      }
    }

    // ОНЛАЙН БОЗОР (аудит 2026-10-31, MEDIUM-2/5): юқоридаги иш эълони шохининг айни нусхаси.
    // Эга ТАСДИҚЛАНГАН эълоннинг ном/тавсиф/расм/нархини ўзгартирса (rules
    // `cheapProductOwnerUpdateOk` `active`ни сақлаб таҳрирлашга рухсат беради) ва бозор
    // авто-тасдиғи ўчиқ бўлса — `pending` (submitMarketAd ҚЎЛДА режимда ёзадиган қиймат).
    // Админ таҳрири (`adminUpdateMarketAd`) `moderatedAt`ни ўзгартиради — тегилмайди.
    // Ҳисоблагич (`views`) ва бошқа майдонлар — content калитлари эмас, тегилмайди.
    // Кейинги триггер `active → pending` ўтишини кўриб `expiresAt`ни янгилайди (пастда).
    if (String(after.type || '') === 'cheap_product'
        && before.status === 'active' && after.status === 'active') {
      const contentKeys = ['title', 'description', 'imageUrls', 'price'];
      const contentChanged = contentKeys.some(
          (k) => JSON.stringify(before[k] ?? null) !== JSON.stringify(after[k] ?? null));
      const moderatedChanged = tsChanged(before.moderatedAt, after.moderatedAt);
      if (contentChanged && !moderatedChanged && !(await isMarketAutoApproveEnabled())) {
        await change.after.ref.update({
          status: 'pending',
          moderationReason: 'owner_edit',
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        });
        return null;
      }
    }

    if (before.status === after.status) return;

    const isMarket = String(after.type || '') === 'cheap_product';
    // F-1 (ega 2026-11-28): eski bozor e'lonlari yopiq — muddat UZAYTIRILMAYDI (mavjud TTL bilan tugaydi).
    const marketRetired = isMarket && marketAdRetired.MARKET_ADS_RETIRED;

    // F-1: QAYTA JOYLASHTIRISH (`inactive → pending`: ega to'g'ridan-to'g'ri yozuvi — rules
    // `cheapProductOwnerUpdateOk` — yoki eski ilova) yopiq → `inactive`ga qaytariladi, jim (push yo'q).
    // Admin yozuvi (`moderatedAt` o'zgaradi) tegilmaydi.
    if (marketRetired && before.status === 'inactive' && after.status === 'pending'
        && !tsChanged(before.moderatedAt, after.moderatedAt)) {
      console.warn(JSON.stringify({
        module: 'market', action: 'onAdUpdate', result: 'reverted',
        errorCode: marketAdRetired.MARKET_AD_RETIRED, adId: change.after.id,
      }));
      await change.after.ref.update({
        status: 'inactive',
        retiredRevertedAt: admin.firestore.FieldValue.serverTimestamp(),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      return null;
    }

    // Авто: pending → active (янги эълон / қайта модерация).
    if (
      isMarket
      && after.status === 'pending'
      && before.status !== 'pending'
      && (await isMarketAutoApproveEnabled())
    ) {
      const patch = {
        status: 'active',
        publishedAt: admin.firestore.FieldValue.serverTimestamp(),
        moderatedAt: admin.firestore.FieldValue.serverTimestamp(),
        moderatedBy: 'auto',
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      };
      // F-1: eski e'lon tahriri qayta tasdiqlansa ham `expiresAt` o'sha-o'sha.
      if (!marketRetired) patch.expiresAt = marketActiveExpiresAt();
      await change.after.ref.update(patch);
      return null;
    }

    // Модерацияга юборилди (эга «Қайта жойлаштириш» босди) — `expiresAt`
    // ЯНГИЛАНАДИ.
    //
    // Усиз қуйидаги тузоқ бор эди (аудит, 2026-09-27): муддати тугаган
    // эълон `inactive` бўлади, эга уни `pending` қилади — лекин
    // `expiresAt` ЎТМИШДА қолади, чунки қоида эгага бу майдонни ёзишга
    // рухсат бермайди (`cheapProductOwnerUpdateOk`). `expirePendingTrips`
    // эса ҳар 1 дақиқада `pending` + муддати ўтганни яна `inactive`
    // қилади. Натижа: авто-тасдиқ ЎЧИРИЛГАН бўлса эълонни қайта
    // жойлаштириб БЎЛМАЙДИ — тугма ишлагандек кўринади, бир дақиқада
    // ҳаммаси ортга қайтади ва админ уни навбатда кўрмайди ҳам.
    //
    // Авто-тасдиқ ёқиқ бўлса юқоридаги тармоқ аллақачон `active` қилиб,
    // ўз муддатини ёзган ва бу ергача етиб келмайди.
    if (isMarket && after.status === 'pending' && before.status !== 'pending') {
      // F-1: eski e'lon — muddat yangilanmaydi (tahrir moderatsiyada, lekin TTL o'sha-o'sha).
      if (marketRetired) return null;
      await change.after.ref.update({
        expiresAt: marketPendingExpiresAt(),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      // Статус ўзгармагани учун бу ёзув триггерни қайта ишга туширмайди
      // (юқоридаги `before.status === after.status` гуарди).
      return null;
    }

    const uid = digits(after.authorPhone || after.ownerId || '');
    if (uid.length < 9) return;

    const preview = String(after.title || after.text || '').trim().slice(0, 120);
    let title = '';
    let body = preview;
    let dataType = 'ad_moderation';
    let screen = isMarket ? 'my_ads' : 'jobs';

    switch (after.status) {
      case 'active':
        title = isMarket
          ? '📢 Бозор эълонингиз жойлаштирилди'
          : '📢 Эълонингиз e\'lon qilindi';
        body = preview
          || (isMarket
            ? 'Онлайн бозорда кўринади'
            : 'ИШ ЭЪЛОН бўлимида кўринади');
        dataType = isMarket ? 'market_ad_published' : 'ad_published';
        break;
      case 'blocked':
        title = '⛔ Эълон блокланди';
        body = preview || 'Админ билан боғланинг';
        break;
      case 'completed':
        title = '✅ Эълон yakunlandi';
        body = preview || '';
        break;
      case 'inactive': {
        if (!isMarket) return;
        // `tsChanged` — аввал `String(Timestamp)` солиштирилар эди ва
        // иккала томонда вақт бўлганда (масалан, тасдиқланган эълонни
        // админ яширганда) ўзгариш кўрилмай, хабар кетмасди.
        const moderatedChanged = tsChanged(before.moderatedAt, after.moderatedAt);
        // Муддати ўзи тугаганми — `expirePendingTrips` шу майдонни ёзади.
        //
        // Бу текширув БИРИНЧИ туриши шарт: автомат тугашда `moderatedAt`
        // ўзгармайди, шунинг учун у қуйидаги «эга ўзи яширди» тармоғига
        // тушиб, жимгина қайтиб кетарди — сотувчи 60 кундан кейин эълони
        // лентадан тушганини УМУМАН билмасди (аудит, 2026-09-27).
        const autoExpired = tsChanged(before.autoExpiredAt, after.autoExpiredAt);
        // F-1: qayta joylashtirish qaytarildi (yuqorida) — jim.
        if (tsChanged(before.retiredRevertedAt, after.retiredRevertedAt)) return;
        // Owner hide — jim; admin reject/hide ва автомат тугаш — хабар.
        if (autoExpired) {
          title = '⏳ Бозор эълонингиз муддати тугади';
        } else if (before.status === 'pending') {
          title = '⛔ Бозор эълони қабул қилинмади';
        } else if (before.status === 'active' && moderatedChanged) {
          title = '🙈 Бозор эълони яширилди';
        } else {
          return;
        }
        body = autoExpired
          ? (preview || (marketRetired ? 'Маҳсулотни «＋» орқали қўшинг' : 'Қайта жойлаштириш — «Менинг эълонларим»да'))
          : (preview || after.adminNote || 'Менинг эълонларимда кўринг');
        dataType = autoExpired ? 'market_ad_expired' : 'market_ad_moderation';
        break;
      }
      case 'pending':
        return;
      default:
        return;
    }

    await notifyUserInApp({
      userId: uid,
      title,
      body,
      category: 'info',
      source: 'ad_moderation',
      dataType,
      screen,
      extraData: { adId: change.after.id, status: after.status },
    });
    return null;
  });

// Сотиш таклифи — админ кўрилди
exports.onSellSubmissionUpdate = functions.runWith(fnCaps.trigger()).firestore
  .document('sell_submissions/{submissionId}')
  .onUpdate(async (change) => {
    const before = change.before.data() || {};
    const after = change.after.data() || {};

    function sellOfferSummary(items) {
      const list = Array.isArray(items) ? items : [];
      if (list.length === 0) return 'Yangi sotish taklifi';
      const first = list[0] || {};
      const name = String(first.productName || first.name || 'Mahsulot').trim();
      if (list.length === 1) return name;
      return `${name} va yana ${list.length - 1} ta mahsulot`;
    }

    async function notifySellForward() {
      const fwdBefore = String(before.forwardAudience || '');
      const fwdAfter = String(after.forwardAudience || '');
      if (!fwdAfter || fwdBefore === fwdAfter) return;

      const title = '🛒 Yangi sotish taklifi';
      const body = sellOfferSummary(after.items);
      const submissionId = change.after.id;

      if (fwdAfter === 'all') {
        await db.collection('admin_news').add({
          title,
          body,
          category: 'info',
          audience: 'all',
          targetUserId: '', // умумий хабар (аудит O-4)
          source: 'sell_offer_forward',
          priority: 6,
          submissionId,
          createdAt: admin.firestore.FieldValue.serverTimestamp(),
        });
        return;
      }

      if (fwdAfter === 'selected') {
        const ids = Array.isArray(after.visibleToUserIds) ? after.visibleToUserIds : [];
        const seen = new Set();
        for (const raw of ids) {
          const uid = digits(raw);
          if (uid.length < 9 || seen.has(uid)) continue;
          seen.add(uid);
          await notifyUserInApp({
            userId: uid,
            title,
            body,
            category: 'info',
            source: 'sell_offer_forward',
            dataType: 'sell_offer',
            screen: 'sell',
            tab: 'forwarded',
            extraData: { submissionId },
            extraNews: { submissionId },
          });
        }
      }
    }

    if (before.status !== after.status && after.status === 'reviewed') {
      const uid = digits(after.userId || after.userPhone || '');
      if (uid.length >= 9) {
        const count = Array.isArray(after.items) ? after.items.length : 0;
        await notifyUserInApp({
          userId: uid,
          title: '📋 Сотиш таклифингиз кўрилди',
          body: `${count} ta mahsulot. Operator tez orada bog\'lanadi.`,
          category: 'info',
          source: 'sell_offer',
          dataType: 'sell_offer',
          screen: 'sell',
          extraData: { submissionId: change.after.id },
        });
      }
    }

    await notifySellForward();
    return null;
  });

// Туғилган кун / қурилма сўрови — тасдиқ ёки рад
exports.onBirthDateRequestUpdate = functions.runWith(fnCaps.trigger()).firestore
  .document('birthdate_change_requests/{requestId}')
  .onUpdate(async (change) => {
    const before = change.before.data() || {};
    const after = change.after.data() || {};
    if (before.status === after.status) return;
    if (after.status !== 'approved' && after.status !== 'rejected') return;

    const uid = digits(after.userId || '');
    if (uid.length < 9) return;

    const approved = after.status === 'approved';
    await notifyUserInApp({
      userId: uid,
      title: approved
        ? '✅ Туғилган кун тасдиқланди'
        : '❌ Туғилган кун сўрови рад этилди',
      body: approved
        ? String(after.requestedBirthDate || '')
        : 'Админ билан чат орқали аниқлашинг',
      category: 'info',
      source: 'identity_request',
      dataType: 'identity',
      screen: 'news',
      tab: 'general',
    });
    return null;
  });

exports.onDeviceChangeRequestUpdate = functions.runWith(fnCaps.trigger()).firestore
  .document('device_change_requests/{requestId}')
  .onUpdate(async (change) => {
    const before = change.before.data() || {};
    const after = change.after.data() || {};
    if (before.status === after.status) return;
    if (after.status !== 'approved' && after.status !== 'rejected') return;

    const uid = digits(after.requestedUserId || after.requestedPhone || '');
    if (uid.length < 9) return;

    const approved = after.status === 'approved';
    await notifyUserInApp({
      userId: uid,
      title: approved
        ? '✅ Қурилма тасдиқланди'
        : '❌ Қурилма сўрови рад этилди',
      body: approved
        ? 'Энди бу телефон билан кириш mumkin'
        : 'Админ билан чат орқали аниқлашинг',
      category: 'info',
      source: 'identity_request',
      dataType: 'identity',
      screen: 'news',
      tab: 'general',
    });
    return null;
  });

/** C-10 (audit 2026-10-16): route push xatosi jim yutilmaydi — bitta qatorli JSON log. */
function logCourierPushFailed(action, routeId, e) {
  console.error(JSON.stringify({
    action,
    routeId,
    result: 'push_failed',
    errorCode: 'COURIER_PUSH_FAILED',
    message: String((e && e.message) || e).slice(0, 200),
  }));
}

// ─── Yangi yetkazib berish reysi → kuryer(ga) push ───────────────────────────
exports.onDeliveryRouteCreate = functions.runWith(fnCaps.trigger()).firestore
  .document('delivery_routes/{routeId}')
  .onCreate(async (snap) => {
    const route = snap.data() || {};
    const courierId = String(route.courierId || '');
    const ordersCount = (route.orders || route.orderIds || []).length;

    if (!courierId) {
      // 13.6.4 — ikkita manba: `provider_presence` (yangi yadro) va
      // `couriers` (ilovani yangilamagan kuryerlar). Token `users`dan.
      // `{ token, refs }` — ўлик токенни тозалаш учун (эга 2026-12-14).
      const targets = await courierPush.onlineCourierTargets();

      if (targets.length === 0) return null;
      const messages = targets.map(({ token }) => ({
        token,
        notification: {
          title: '📦 Yangi yetkazib berish reysi',
          body: `${ordersCount} ta buyurtma tayyor`,
        },
        data: { type: 'new_route', routeId: snap.id },
        android: { priority: 'high' },
      }));
      try {
        await fcmCleanup.afterSendEach(await admin.messaging().sendEach(messages), targets, { source: 'onDeliveryRouteCreate' });
      } catch (e) {
        logCourierPushFailed('onDeliveryRouteCreate', snap.id, e);
      }
      return null;
    }

    // 13.6.4 — `users.fcmToken` birinchi: `couriers.fcmToken` faqat
    // kuryer onlayn bo'lganda yoziladi, ya'ni admin yaratgan va hali
    // hech qachon onlayn bo'lmagan kuryer push OLMAY qolardi.
    const token = await courierPush.resolveToken(courierId);
    if (!token) return null;

    try {
      await admin.messaging().send({
        token,
        notification: {
          title: '📦 Sizga reys tayinlandi',
          body: `${ordersCount} ta buyurtma yetkazish kerak`,
        },
        data: { type: 'assigned_route', routeId: snap.id },
        android: { priority: 'high' },
      });
    } catch (e) {
      logCourierPushFailed('onDeliveryRouteCreate', snap.id, e);
      await fcmCleanup.afterSendError(e, { token, refs: courierPush.tokenRefs(courierId), source: 'onDeliveryRouteCreate' });
    }
    return null;
  });

// Kuryer keyinroq tayinlanganda notification (onUpdate trigger)
exports.onDeliveryRouteAssign = functions.runWith(fnCaps.trigger()).firestore
  .document('delivery_routes/{routeId}')
  .onUpdate(async (change) => {
    const before = change.before.data() || {};
    const after  = change.after.data()  || {};

    const oldCourier = String(before.courierId || '');
    const newCourier = String(after.courierId  || '');
    if (!newCourier || newCourier === oldCourier) return null;

    const ordersCount = (after.orders || after.orderIds || []).length;

    // 13.6.4 — bitta manba (`courier_push.js`), uchta joyda takrorlanmaydi.
    const token = await courierPush.resolveToken(newCourier);
    if (!token) return null;

    try {
      await admin.messaging().send({
        token,
        notification: {
          title: '📦 Sizga reys tayinlandi',
          body: `${ordersCount} ta buyurtma yetkazish kerak`,
        },
        data: { type: 'assigned_route', routeId: change.after.id },
        android: { priority: 'high' },
      });
    } catch (e) {
      logCourierPushFailed('onDeliveryRouteAssign', change.after.id, e);
      await fcmCleanup.afterSendError(e, { token, refs: courierPush.tokenRefs(newCourier), source: 'onDeliveryRouteAssign' });
    }
    return null;
  });

// ─── Marshrut pending trip → haydovchiga high-priority FCM ───────────────────
exports.onMarshrutTripCreate = functions.runWith(fnCaps.trigger()).firestore
  .document('trips/{tripId}')
  .onCreate(async (snap) => {
    const trip = snap.data() || {};
    if (trip.taxiType !== 'marshrut') return null;
    if (trip.status !== 'pending') return null;

    const driverId = digits(trip.targetDriverId || trip.driverId || '');
    if (!driverId) return null;

    const [userDoc, driverDoc] = await Promise.all([
      db.collection('users').doc(driverId).get(),
      db.collection('drivers').doc(driverId).get(),
    ]);
    const token = userDoc.data()?.fcmToken || driverDoc.data()?.fcmToken || '';
    if (!token) {
      console.warn('onMarshrutTripCreate: driver token topilmadi', driverId);
      return null;
    }

    const pickup = trip.pickupMfy || trip.pickupAddr || 'Йўловчи';
    const dropoff = trip.dropoffMfy || trip.toAddr || 'Манзил';
    // Махфийлик 2-қисм (эга 2026-12-15 «ҳа»): қабулгача пушда (қулф экранида ҳам кўринади, visibility public) йўловчи
    // рақами ЙЎҚ — сукут. `settings/privacy.marshrutPushNoPhone == false` — фақат авария калити (аввалги хулқ).
    // Илова (барча версиялар) пушдаги `data.userPhone`ни ўқимайди (push_navigation.dart: фақат tripId → панел);
    // ҳайдовчи рақамни аввалгидек сафар ҳужжатидан (`trips/{id}.userPhone`) кўради — қабул оқими ўзгармайди.
    const phone = (await privacySettings.marshrutPushNoPhone()) ? '' : (trip.userPhone || '');
    const timeout = Number(trip.offerTimeoutSeconds || 0);
    const title = '🚐 Янги маршрут сўрови';
    const body = `${pickup} → ${dropoff}${phone ? ' • ' + phone : ''}`;

    try {
      await admin.messaging().send({
        token,
        notification: { title, body },
        data: {
          type: 'marshrut_request',
          tripId: snap.id,
          pickupMfy: String(pickup),
          dropoffMfy: String(dropoff),
          userPhone: String(phone),
          offerTimeoutSeconds: String(timeout),
        },
        android: {
          priority: 'high',
          ttl: 30 * 1000,
          notification: {
            channelId: 'incoming_ride',
            sound: 'default',
            priority: 'max',
            visibility: 'public',
            notificationCount: 1,
          },
        },
        apns: {
          payload: {
            aps: {
              sound: 'default',
              category: 'MARSHRUT_REQUEST',
            },
          },
        },
      });
    } catch (e) {
      console.error('onMarshrutTripCreate FCM xato:', e);
      await fcmCleanup.afterSendError(e, { token, refs: [userDoc.ref, driverDoc.ref], source: 'onMarshrutTripCreate' });
    }
    return null;
  });

// Такси статуси ўзгарганда
exports.onTripUpdate = functions.runWith(fnCaps.trigger()).firestore
  .document('trips/{tripId}')
  .onUpdate(async (change) => {
    const before = change.before.data();
    const after  = change.after.data();
    const tripId = change.after.id;
    const statusChanged = before.status !== after.status;

    // Local taxi: passenger selected a driver — notify driver (FCM).
    const prevTarget = String(before.targetDriverId || '');
    const newTarget = String(after.targetDriverId || '');
    const taxiType = after.taxiType || '';
    const isLocal = taxiType === 'local' || taxiType === 'alone';
    if (
      newTarget &&
      newTarget !== prevTarget &&
      after.status === 'searching' &&
      isLocal
    ) {
      const driverSnap = await db.collection('drivers').doc(newTarget).get();
      const userSnap = await db.collection('users').doc(newTarget).get();
      const fcmToken =
        driverSnap.data()?.fcmToken || userSnap.data()?.fcmToken || '';
      if (fcmToken) {
        const fromAddr = after.fromAddr || '';
        const toAddr = after.toAddr || '';
        try {
          await admin.messaging().send({
            token: fcmToken,
            notification: {
              title: 'Янги буюртма!',
              body: toAddr ? `${fromAddr} → ${toAddr}` : fromAddr,
            },
            data: {
              type: 'local_trip_request',
              tripId: tripId,
              screen: 'local_trip_request',
            },
            android: { priority: 'high' },
          });
        } catch (e) {
          console.warn('local_trip_request FCM xato:', newTarget, e);
          await fcmCleanup.afterSendError(e, { token: fcmToken, refs: [driverSnap.ref, userSnap.ref], source: 'localTripRequest' });
        }
      }
    }

    if (!statusChanged) return;

    if (after.status === 'cancelled' && (after.taxiType || '') === 'marshrut') {
      const cancelledBy = String(after.cancelledBy || '');
      if (
        before.status === 'accepted' &&
        (cancelledBy === 'passenger' || cancelledBy === 'user')
      ) {
        const userPhone = digits(after.userPhone || '');
        if (userPhone.length >= 9 && after.marshrutBlockCounted !== true) {
          await applyMarshhrutCancelBlock(userPhone);
        }
      }
    }

    let localCancelFb = after.localCancelFeedback || null;

    // Mahalliy taksi: trip `accepted`dan QANDAY chiqmasin (yo'lovchi/admin
    // bekor, expired, tark etish, yakun) — haydovchi bo'shatiladi. Avval faqat
    // yo'lovchi bekorida bo'shatilardi → admin bekor qilsa `isBusy` abadiy
    // true qolib, haydovchi boshqa buyurtma ololmasdi.
    // Haydovchi tark etdi (accepted → searching): oldingi haydovchining
    // «Yetib keldim» belgisi (`arrivedAt`) o'chiriladi. Aks holda keyingi
    // haydovchi qabul qilganda yo'lovchi darhol «yetib keldi» ko'radi, yangi
    // haydovchi esa rules (faqat bir marta) tufayli o'zi belgilay olmaydi.
    // Faqat o'sha eski qiymat bo'lsa (yangi haydovchi belgilagan bo'lsa tegmaymiz).
    if (isLocal && before.status === 'accepted' && after.status === 'searching'
        && after.arrivedAt) {
      try {
        const staleMs = after.arrivedAt.toMillis ? after.arrivedAt.toMillis() : null;
        await db.runTransaction(async (t) => {
          const cur = await t.get(change.after.ref);
          const a = (cur.data() || {}).arrivedAt;
          if (a && a.toMillis && a.toMillis() === staleMs) {
            t.update(change.after.ref, {
              arrivedAt: admin.firestore.FieldValue.delete(),
            });
          }
        });
      } catch (e) {
        console.error('clear stale arrivedAt failed:', tripId, e.message || e);
      }
    }

    if (isLocal && before.status === 'accepted' && after.status !== 'accepted') {
      const localDriverId = String(
          before.acceptedDriverId || before.driverId || '');
      if (localDriverId) {
        try {
          const other = await db.collection('trips')
              .where('acceptedDriverId', '==', localDriverId)
              .where('status', '==', 'accepted')
              .limit(1)
              .get();
          // Haydovchi shu orada boshqa safarni olgan bo'lsa — tegmaymiz.
          if (other.empty) {
            await db.collection('drivers').doc(localDriverId).update({
              isBusy: false,
              updatedAt: admin.firestore.FieldValue.serverTimestamp(),
            });
          }
        } catch (e) {
          console.error('release driver isBusy failed:', e);
        }
      }
    }

    if (
      after.status === 'cancelled' &&
      (after.taxiType === 'local' || after.taxiType === 'alone') &&
      (after.cancelledBy === 'passenger' || after.cancelledBy === 'user')
    ) {

      // Faqat qabuldan keyingi bekor — qidiruv bekorida blok yo'q.
      // Block count + trip.localTaxiBlockCounted bitta txn (TOCTOU yo'q).
      if (
        before.status === 'accepted' &&
        after.localTaxiBlockCounted !== true
      ) {
        const userPhone = digits(after.userPhone || '');
        if (userPhone.length >= 9) {
          try {
            const blockResult = await applyLocalTaxiCancelBlock(userPhone, {
              tripRef: change.after.ref,
            });
            localCancelFb = {
              level: blockResult.level || 'none',
              cancelCount: blockResult.cancelCount || 0,
              remaining: blockResult.remaining != null
                  ? blockResult.remaining
                  : null,
              blockMinutes: blockResult.blockMinutes != null
                  ? blockResult.blockMinutes
                  : null,
            };
          } catch (e) {
            console.error('applyLocalTaxiCancelBlock failed:', e);
          }
        }
      }
    }

    const uid   = (after.userPhone || '').replace(/[^\d]/g, '');
    const user  = await admin.firestore().collection('users').doc(uid).get();
    const token = user.data()?.fcmToken;

    let title = '', body = '';
    switch (after.status) {
      case 'accepted':
        title = '🚕 Ҳайдовчи топилди!';
        body  = `${after.acceptedDriverName || ''} • ${after.acceptedDriverCar || ''}`;
        break;
      case 'completed':
        title = '✅ Сафар якунланди!';
        body  = after.fare
          ? `Йўлкира: ${after.fare} сўм`
          : 'Яхши сафар бўлди!';
        break;
      case 'cancelled':
        if (after.cancelReason === 'no_room' && after.notifyPassengerReroute) {
          title = 'Жой қолмаган';
          body = 'Сиз учун бошқа ҳайдовчи қидирилмоқда';
          break;
        }
        if (after.cancelledBy === 'driver') return null;
        {
          const fb = localCancelFb || {};
          if (fb.level === 'block') {
            title = '⛔ Чақирув вақтинча ёпилди';
            body = `Қабулдан кейин ${fb.cancelCount || 5} марта бекор.`
                + ` Маҳаллий такси ${fb.blockMinutes || 15} дақиқага чекланди.`;
          } else if (fb.level === 'hard') {
            title = '🚫 Охирги огоҳлантириш';
            body = `Қабулдан кейин ${fb.cancelCount} марта бекор қилдингиз.`
                + ` Яна 1 марта бекор қилсангиз`
                + ` ${Math.round(LOCAL_CANCEL_BLOCK_MS / 60000)} дақиқа блок.`;
          } else if (fb.level === 'soft') {
            title = '⚠️ Эслатма';
            body = `Қабулдан кейин ${fb.cancelCount} марта бекор.`
                + ` Яна ${fb.remaining != null ? fb.remaining : 2} мартадан`
                + ` кейин чақирув вақтинча ёпилади.`;
          } else {
            title = '❌ Сафар бекор қилинди';
            body  = 'Яна уриниб кўринг';
          }
        }
        break;
      default: return;
    }

    const chatText = `${title}\n${body}`.trim();
    await appendSystemSupportChatMessage(uid, chatText);

    const fcmTitle = `📢 Админ: ${title}`;
    const fcmBody = body || 'Хабар';

    if (token) {
      const taxiType = after.taxiType || '';
      const isMarshrut = taxiType === 'marshrut';
      const isLocal = taxiType === 'local' || taxiType === 'alone';
      const dataPayload = after.status === 'accepted'
        ? {
            type: isMarshrut
              ? 'marshrut_accepted'
              : (isLocal ? 'local_trip_accepted' : 'trip'),
            status: 'accepted',
            screen: isMarshrut
              ? 'marshrut_accepted'
              : (isLocal ? 'local_taxi' : 'marshrut'),
            tripId: tripId,
          }
        : { type: 'trip', status: after.status, screen: 'marshrut' };

      await admin.messaging().send({
        token,
        notification: { title: fcmTitle, body: fcmBody },
        data: dataPayload,
        android: { priority: 'high' },
      }).catch(async (e) => {
        await fcmCleanup.afterSendError(e, { token, refs: [user.ref], source: 'onTripUpdate' });
        throw e; // аввалги хатти-ҳаракат ўзгармайди
      });
    }

    // Mahalliy yo'lkira: faqat destination + Directions bilan lock qilinadi
    // (client LocalTripFareLockService). Accept paytida soxta estimate yozilmaydi.
  });

// Админ/мижоз чат хабарлари учун push
/**
 * `support_chats/{chatId}.awaitingAdmin` — хабар вақти бўйича МОНОТОН:
 * кечикиб ишлаган триггер (эскироқ хабар) янгироқ ҳолатни ўзгартирмайди
 * (`awaitingAdminMsgAt` транзакцияда солиштирилади). Майдонлар фақат CF.
 */
async function markSupportChatAwaiting(chatId, awaiting, msgTime) {
  const ref = db.collection('support_chats').doc(chatId);
  const at = msgTime || admin.firestore.Timestamp.now();
  await db.runTransaction(async (t) => {
    const s = await t.get(ref);
    const prev = s.exists ? (s.data() || {}).awaitingAdminMsgAt : null;
    if (prev && typeof prev.toMillis === 'function' &&
        prev.toMillis() > at.toMillis()) {
      return;
    }
    t.set(ref, { awaitingAdmin: awaiting, awaitingAdminMsgAt: at }, { merge: true });
  });
}

exports.onSupportChatMessageCreate = functions.runWith(fnCaps.trigger()).firestore
  .document('support_chats/{chatId}/messages/{messageId}')
  .onCreate(async (snap, context) => {
    const data = snap.data() || {};
    if (data.systemOrder) return;
    const fromAdmin = !!data.fromAdmin;
    const chatId = context.params.chatId;
    const userUid = digits(chatId);
    if (!userUid) return;

    // «Жавоб кутмоқда» (админ badge'и): сўнгги оддий хабар мижозданми.
    // Аввал badge `lastFromAdmin == false` ни санарди, илова эса мижоз
    // админ жавобини ЎҚИГАНДА ҳам `lastFromAdmin: false` ёзади — жавоб
    // берилган чатлар ҳам «кутмоқда»га тушарди (админ аудити O-5).
    await markSupportChatAwaiting(chatId, !fromAdmin, snap.createTime)
      .catch((err) => {
        console.error('support chat awaitingAdmin:', err.message || err);
      });

    if (fromAdmin && userUid) {
      await db.collection('users').doc(userUid).set({
        homeBadgePersonal: admin.firestore.FieldValue.increment(1),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      }, { merge: true }).catch((err) => {
        console.error('support chat homeBadgePersonal:', err.message || err);
      });
    }

    // Ҳозирча админ токени users коллекциясида role=admin бўлса шу ердан олинади.
    let targetToken = '';
    let targetRef = null; // токен ўқилган ҳужжат — ўлик токенни тозалаш учун (эга 2026-12-14)
    if (fromAdmin) {
      const userDoc = await db.collection('users').doc(userUid).get();
      targetToken = userDoc.data()?.fcmToken || '';
      targetRef = userDoc.ref;
    } else {
      const adminSnap = await db.collection('users')
        .where('role', '==', 'admin')
        .limit(1)
        .get();
      if (!adminSnap.empty) {
        // `docs` — JS массив: `.first` йўқ (Dart одати), аввал шу ерда
        // TypeError чиқиб админга push умуман кетмасди.
        targetToken = adminSnap.docs[0].data().fcmToken || '';
        targetRef = adminSnap.docs[0].ref;
      }
    }
    if (!targetToken) return;

    const title = fromAdmin ? '💬 Админдан янги хабар' : '💬 Мижоздан янги хабар';
    const body = String(data.text || '').trim().slice(0, 120) || 'Янги хабар';
    await admin.messaging().send({
      token: targetToken,
      notification: { title, body },
      data: {
        type: 'support_chat',
        chatId: userUid,
      },
      android: { priority: 'high' },
    }).catch(async (e) => {
      await fcmCleanup.afterSendError(e, { token: targetToken, refs: [targetRef], source: 'onSupportChatMessageCreate' });
      throw e; // аввалги хатти-ҳаракат ўзгармайди
    });
  });

// 1-марта рўйхатдан ўтган мижозларга 3 кун давомида кунлик промо-хабар
exports.sendDailyOnboardingPromo = functions.runWith(fnCaps.scheduler()).pubsub
  .schedule('0 10 * * *') // ҳар куни 10:00
  .timeZone('Asia/Tashkent')
  .onRun(async () => {
    const now = new Date();
    const usersSnap = await db.collection('users')
      .limit(500)
      .get();

    // Ҳайдовчи — ҳуқуқдан (янги оқимда `role: driver` ёзилмайди).
    const driverUids = await driverAudience.taxiDriverUids(db);
    const tasks = [];
    for (const doc of usersSnap.docs) {
      const u = doc.data() || {};
      const role = String(u.role || 'user');
      if (role === 'admin' || role === 'driver' || role === 'courier') continue;
      if (driverUids.has(canonicalUid(doc.id))) continue;
      const token = u.fcmToken || '';
      if (!token) continue;

      const createdAt = u.createdAt;
      if (!createdAt || !createdAt.toDate) continue;
      const createdDate = createdAt.toDate();
      const dayDiff = Math.floor((now - createdDate) / (24 * 60 * 60 * 1000));
      if (dayDiff < 0 || dayDiff > 2) continue; // фақат дастлабки 3 кун

      const lastPromoDay = u.lastPromoDay || '';
      const dayKey = `${now.getFullYear()}-${now.getMonth() + 1}-${now.getDate()}`;
      if (lastPromoDay === dayKey) continue; // кунига 1 марта

      const useProbTheoryMessage = Math.random() < 0.45;
      const body = useProbTheoryMessage
        ? 'Эҳтимолий фойдали алмашинув: гўшт ўрнига сут, гуруч, тухум ва бошқа маҳсулотлар билан ҳисоб-китоб қилиш мумкин.'
        : 'Бизда сут, қатиқ, тухум, гуруч ва бошқа қишлоқ хўжалик маҳсулотлари билан ҳам ҳисоб-китоб қилиш имкони бор.';

      tasks.push(
        admin.messaging().send({
          token,
          notification: {
            title: '📢 Янги таклиф',
            body,
          },
          data: {
            type: 'daily_promo',
            day: String(dayDiff + 1),
          },
          android: { priority: 'high' },
        }).catch(async (e) => {
          await fcmCleanup.afterSendError(e, { token, refs: [doc.ref], source: 'sendDailyOnboardingPromo' });
          throw e; // аввалгидек: йиқилган push'да `lastPromoDay` ёзилмайди
        }).then(() => db.collection('users').doc(doc.id).set({
          lastPromoDay: dayKey,
          promoSentCount: admin.firestore.FieldValue.increment(1),
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        }, { merge: true }))
      );
    }

    await Promise.all(tasks);
    return null;
  });

// ══════════════════════════════════════
// BALANCE (ҳисоб-китоб / кошелёк) — callable
// ══════════════════════════════════════

/**
 * Панел роллари (эга 2026-12-07, диспетчер доираси «A»: «фақат буюртмалар ва курьерлар»).
 *  - `ADMIN_PANEL_ROLES` — admin/superadmin: тариф, модул, модерация, пул, қурилма/рол, созламалар ва ҳ.к.
 *  - `OPS_PANEL_ROLES` — + dispatcher: ФАҚАТ буюртма ҳолати ва курьер амаллари (`assertOpsAdmin`).
 */
const ADMIN_PANEL_ROLES = Object.freeze(['admin', 'superadmin']);
const OPS_PANEL_ROLES = Object.freeze(['admin', 'superadmin', 'dispatcher']);

/** Админ амали — фақат admin/superadmin (dispatcher ЭМАС, эга 2026-12-07). */
async function assertAdmin(operatorPhone, context) {
  return assertPanelRole(operatorPhone, context, ADMIN_PANEL_ROLES);
}

/** Буюртма/курьер амали — admin/superadmin/dispatcher (эга 2026-12-07, вариант A). */
async function assertOpsAdmin(operatorPhone, context) {
  return assertPanelRole(operatorPhone, context, OPS_PANEL_ROLES);
}

async function assertPanelRole(operatorPhone, context, roles) {
  if (!context || !context.auth) {
    throw new functions.https.HttpsError(
      'unauthenticated', 'Login required');
  }
  const tokenPhone = String(
    context.auth.token.phone_number || '').replace(/\D/g, '');
  const opDigits = digits(operatorPhone);
  // Rol FAQAT token telefoni bo'yicha aniqlanadi. Avval token'da telefon
  // bo'lmasa (anonim sessiya — `signInAnonymously`) klient yuborgan
  // `adminPhone`ga ishonilardi: admin raqamini bilgan har kim (u web
  // bundle'da ochiq turadi) har bir admin callable'ni chaqira olardi.
  // Admin web (`adminWebSignIn`) va mobil kirish (`createPhoneCustomToken`)
  // token'ga doimiy `phone_number` claim qo'yadi — haqiqiy admin bunga
  // tegmaydi.
  if (!tokenPhone) {
    throw new functions.https.HttpsError(
      'permission-denied', 'Phone login required');
  }
  const phoneForLookup = tokenPhone;

  if (opDigits) {
    const canonOp = canonicalUid(opDigits);
    const canonTok = canonicalUid(tokenPhone);
    if (canonOp !== canonTok && opDigits !== tokenPhone) {
      throw new functions.https.HttpsError(
        'permission-denied', 'Phone mismatch');
    }
  }

  const found = await findUserDocByPhone(phoneForLookup);
  if (!found) {
    throw new functions.https.HttpsError(
      'permission-denied', 'User not found');
  }
  // `findUserDocByPhone` — канон (998…) ҳужжат биринчи; у бор бўлса эски 9 хонали ҳужжатдаги рол ҳисобга олинмайди.
  const role = (found.snap.data() || {}).role || 'user';
  if (!roles.includes(role)) {
    throw new functions.https.HttpsError(
      'permission-denied', 'Admin only');
  }
  return found.docId;
}

async function assertAdminOrDriver(operatorPhone, context) {
  if (!context || !context.auth) {
    throw new functions.https.HttpsError(
      'unauthenticated', 'Login required');
  }
  const uid = digits(operatorPhone);
  if (!uid) throw new functions.https.HttpsError(
    'invalid-argument', 'operatorPhone');

  const tokenPhone = String(
    context.auth.token.phone_number || '').replace(/\D/g, '');
  const tokenUid = String(context.auth.uid || '');
  if (tokenPhone !== uid && tokenUid !== uid) {
    throw new functions.https.HttpsError(
      'permission-denied', 'Phone mismatch');
  }

  return db.collection('users').doc(uid).get().then((doc) => {
    const role = (doc.data() || {}).role || 'user';
    if (role !== 'admin' && role !== 'driver') {
      throw new functions.https.HttpsError('permission-denied', 'Not allowed');
    }
    return uid;
  });
}

function userUid(phone) {
  const uid = digits(phone);
  if (!uid || uid.length < 9) {
    throw new functions.https.HttpsError('invalid-argument', 'userPhone');
  }
  return uid;
}

/**
 * Hisobot denormalizatsiyasi: user hujjatidan regionId/districtId/serviceAreaId
 * ni order/trip hujjatiga bosish uchun (faqat boʻsh emas maydonlar).
 * Xizmat mavjudligiga taʼsir qilmaydi — faqat hisobot/dashboard uchun.
 */
function geoReportStamp(userData) {
  const u = userData || {};
  const out = {};
  const region = String(u.regionId || '').trim();
  const district = String(u.districtId || '').trim();
  const area = String(u.serviceAreaId || '').trim();
  if (region) out.regionId = region;
  if (district) out.districtId = district;
  if (area) out.serviceAreaId = area;
  return out;
}

/**
 * `creditChange` бир чақирувда ҳамёнга ёзиладиган қайтимнинг юқори чеги
 * (сўм). Эга қарори 2026-10-08 (ҳамён аудити K-6): 50 000. Чегдан ошса —
 * рад (қисман ёзилмайди), катта сумма фақат finance `cashExchange` орқали.
 */
const CREDIT_CHANGE_MAX_UZS = 50000;

/** Нақд қайтим → Balance (credit) */
exports.creditChange = functions.https.onCall(async (data, context) => {
  // `driver` ЙЎҚ: `role: 'driver'`ни ҳар қандай фойдаланувчи ўзига ёза олади
  // (rules `usersWebLooseDriverPromotion`), сумма эса клиентдан — бу ҳар
  // кимга чексиз кредит берарди (ҳамён аудити 2026-10-07, K-6). Ҳайдовчи
  // қайтими 2026-07-09 дан бери Settlement Ledger орқали (йўловчи тасдиғи).
  // dispatcher ЙЎҚ (эга 2026-12-07, вариант A: пул амаллари — фақат admin/superadmin).
  const { uid: operatorUid, role: operatorRole } = await requireCallerRole(
    context,
    ADMIN_PANEL_ROLES,
    'Operator role required',
  );

  const userPhone = String(data.userPhone || '');
  const orderTotal = parseInt(String(data.orderTotal ?? 0), 10);
  const cashPaid = parseInt(String(data.cashPaid ?? 0), 10);
  const refType = String(data.refType || 'order');
  const refId = String(data.refId || '');
  const module = String(data.module || 'bread');
  const idempotencyKey = String(data.idempotencyKey || '').trim();

  if (!idempotencyKey) {
    throw new functions.https.HttpsError('invalid-argument', 'idempotencyKey required');
  }
  // Манфий `orderTotal` қайтимни сунъий оширарди; NaN — ички хато эди.
  if (!Number.isSafeInteger(orderTotal) || orderTotal < 0
      || !Number.isSafeInteger(cashPaid) || cashPaid < 0) {
    throw new functions.https.HttpsError(
        'invalid-argument', 'orderTotal/cashPaid: manfiy bo\'lmagan butun son');
  }

  const uid = userUid(userPhone);
  // Ega 2026-12-07: operator o'z hamyoniga qaytim yozolmaydi (9/12 alias bilan).
  financeGuards.assertNotSelfOperation(context, uid, { action: 'creditChange', extraCallerIds: [operatorUid] });
  const delta = cashPaid - orderTotal;
  if (delta > CREDIT_CHANGE_MAX_UZS) {
    throw new functions.https.HttpsError(
        'invalid-argument',
        `Qaytim ${CREDIT_CHANGE_MAX_UZS} so'mdan oshmasin`,
        { errorCode: 'CREDIT_CHANGE_OVER_LIMIT', limit: CREDIT_CHANGE_MAX_UZS });
  }
  const idemRef = db.collection('wallet_idempotency').doc(idempotencyKey);

  const existing = await idemRef.get();
  if (existing.exists) {
    return existing.data().result || { ok: true, duplicate: true };
  }

  if (delta <= 0) {
    const result = { ok: true, credited: 0, delta };
    await idemRef.set({
      type: 'creditChange',
      result,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    return result;
  }

  const ledgerId = db.collection('users').doc(uid).collection('wallet_ledger').doc().id;

  await db.runTransaction(async (t) => {
    const idemSnap = await t.get(idemRef);
    if (idemSnap.exists) return;

    const userRef = db.collection('users').doc(uid);
    const userSnap = await t.get(userRef);
    const prev = (userSnap.data() && userSnap.data().bonusBalance) || 0;
    const next = prev + delta;

    // Ledger ko'zgusi (READ fazasi) — yozuvlardan oldin.
    const bonusCtx = await settlementLedger.prepareBonusInTx(t, db, uid, {
      idempotencyKey,
    });

    t.set(userRef, {
      bonusBalance: next,
      balanceUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });

    t.set(userRef.collection('wallet_ledger').doc(ledgerId), {
      type: 'change_accrued',
      amount: delta,
      module,
      refType,
      refId,
      meta: { orderTotal, cashPaid },
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      createdBy: operatorUid,
    });

    // Ledger ko'zgusi (WRITE fazasi) — Dr admin_clearing / Cr passenger_credit.
    settlementLedger.commitBonusInTx(t, bonusCtx, {
      delta,
      kind: 'change_accrued',
      refType,
      refId,
      meta: { module, orderTotal, cashPaid },
      postedBy: operatorUid,
      postedRole: operatorRole,
    });

    // admin_audit — ledger yozuvi bilan AYNI tranzaksiyada (ega 2026-12-07, 41-band).
    financeGuards.writeAuditInTx(t, {
      action: 'credit_change', actor: operatorUid, actorRole: operatorRole, target: uid,
      amount: delta, opId: idempotencyKey, reason: `${refType}:${refId}`.slice(0, 300),
      extra: { module },
    });

    t.set(idemRef, {
      type: 'creditChange',
      result: { ok: true, credited: delta, ledgerId },
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  });

  return { ok: true, credited: delta };
});

/**
 * W-2 (takrorlanishlar auditi 2026-11-28, ega 2026-11-28): eski pul endpointlari O'CHIRILDI (debitForOrder, requestPayout, checkWithdrawalLimit).
 * Клиент чақирувлари 2026-06-14 (a6a0ac37) да олиб ташланган, `checkWithdrawalLimit`ни клиент
 * ҳеч қачон чақирмаган; Cloud Logging 2026-10-29…11-28 — 0 чақирув. Ўрнига: ҳамёндан тўлов —
 * `placeOrderPostPaid` ва модул callable'лари; ечиш — `requestWalletWithdraw` /
 * `walletToCash` / `cashExchange`. `creditSupplier` (админ) — ҚОЛДИ: `courier_payout.js` қўлда тўлов йўли.
 * 17-band (ega 2026-11-28): ENDPOINT_RETIRED stub'lari ham manbadan olib tashlandi — jonli nusxalarni
 * egasi `firebase functions:delete` bilan o'chiradi (docs/takrorlanishlar_17_band_2026-11-28_uz.md).
 */

// W-2 (ega 2026-11-28): creditSupplier ATAYLAB qoldirildi — `courier_payout.js` qo'lda to'lov yo'li
// (autoPayoutEnabled=false bo'lganda moliya shu bilan to'laydi; courier_payout_cf testlari). Faqat admin/superadmin.
/** Сут, тухум, гуруч, гўшт, қатиқ … таъминотчи кредити (админ) — сумма аниқ. */
exports.creditSupplier = functions.https.onCall(async (data, context) => {
  const { uid: adminUid, role: adminRole } = await requireCallerRole(
    context,
    ['admin', 'superadmin'],
    'Admin role required',
  );

  const userPhone = String(data.userPhone || '');
  const amount = parseInt(String(data.amount ?? 0), 10);
  const note = String(data.note || '');
  const dateKey = String(data.dateKey || '').trim();
  const module = String(data.module || 'milk').trim() || 'milk';

  if (!dateKey) {
    throw new functions.https.HttpsError('invalid-argument', 'dateKey required (YYYY-M-D)');
  }
  if (!Number.isFinite(amount) || amount <= 0) {
    throw new functions.https.HttpsError('invalid-argument', 'amount must be positive');
  }

  const uid = userUid(userPhone);
  // Ega 2026-12-07: admin o'z hamyoniga ta'minotchi krediti yozolmaydi (9/12 alias bilan).
  financeGuards.assertNotSelfOperation(context, uid, { action: 'creditSupplier', extraCallerIds: [adminUid] });
  const safeMod = module.replace(/[^a-zA-Z0-9_-]/g, '_').slice(0, 40) || 'milk';
  const idempotencyKey = `supplier_${uid}_${dateKey}_${safeMod}`;

  const existing = await db.collection('wallet_idempotency').doc(idempotencyKey).get();
  if (existing.exists) {
    return existing.data().result || { ok: true, duplicate: true };
  }

  // Ikkinchi tasdiq (ega 2026-12-07): summa chegaradan katta bo'lsa — finance_approvals pending.
  const pending = await maybeRequestFinanceApproval({
    kind: 'creditSupplier', action: 'supplier_credit', opId: idempotencyKey, userUid12: uid, amount,
    callerUid: adminUid, callerRole: adminRole, reason: note,
    params: { dateKey, module: safeMod, productKind: module.slice(0, 40), note: String(note).slice(0, 300) },
  });
  if (pending) return pending;

  return runCreditSupplierOp({ adminUid, adminRole, uid, amount, dateKey, safeMod, note, productKind: module });
});

/**
 * Ta'minotchi krediti yadrosi (creditSupplier). `approval` berilsa — ikkinchi tasdiq yo'li
 * (precheck + `approved` AYNI tx da).
 */
async function runCreditSupplierOp({
  adminUid, adminRole, uid, amount, dateKey, safeMod, note, productKind = '', approval = null, approverNote = '',
}) {
  if (!dateKey || !safeMod || !Number.isSafeInteger(amount) || amount <= 0) {
    throw new functions.https.HttpsError('failed-precondition', 'So\'rov buzilgan',
        { errorCode: 'FINANCE_APPROVAL_INVALID' });
  }
  financeGuards.assertNotSelfOperation(null, uid, { action: 'creditSupplier', extraCallerIds: [adminUid] });
  const idempotencyKey = `supplier_${uid}_${dateKey}_${safeMod}`;
  const idemRef = db.collection('wallet_idempotency').doc(idempotencyKey);
  const ledgerId = db.collection('users').doc(uid).collection('wallet_ledger').doc().id;

  await db.runTransaction(async (t) => {
    const idemSnap = await t.get(idemRef);
    if (approval) await financeGuards.assertApprovalClaimedInTx(t, approval.id, adminUid);
    if (idemSnap.exists) {
      if (approval) financeGuards.markApprovedInTx(t, approval.id, adminUid, adminRole);
      return;
    }

    const userRef = db.collection('users').doc(uid);
    const userSnap = await t.get(userRef);
    const prev = (userSnap.data() && userSnap.data().bonusBalance) || 0;
    const next = prev + amount;

    // Ledger ko'zgusi (READ fazasi) — V2: supplier_payable funding.
    const bonusCtx = await settlementLedger.prepareBonusInTx(t, db, uid, {
      idempotencyKey,
      fundingAccount: settlementLedger.supplierPayableAccount(uid),
    });

    t.set(userRef, {
      bonusBalance: next,
      balanceUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });

    t.set(userRef.collection('wallet_ledger').doc(ledgerId), {
      type: 'supplier_credit',
      amount,
      module: safeMod,
      refType: 'supplier_day',
      refId: dateKey,
      meta: { note, productKind },
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      createdBy: adminUid,
    });

    // Ledger ko'zgusi (WRITE fazasi) — Dr admin_clearing / Cr passenger_credit.
    settlementLedger.commitBonusInTx(t, bonusCtx, {
      delta: amount,
      kind: 'supplier_credit',
      refType: 'supplier_day',
      refId: dateKey,
      meta: { module: safeMod, note },
      postedBy: adminUid,
      postedRole: adminRole,
    });

    // admin_audit — ledger yozuvi bilan AYNI tranzaksiyada (ega 2026-12-07, 41-band).
    financeGuards.writeAuditInTx(t, {
      action: 'supplier_credit', actor: adminUid, actorRole: adminRole, target: uid,
      amount, opId: idempotencyKey, reason: note,
      extra: { module: safeMod, dateKey, ...financeApprovalAuditExtra(approval, approverNote) },
    });
    if (approval) financeGuards.markApprovedInTx(t, approval.id, adminUid, adminRole);

    t.set(idemRef, {
      type: 'creditSupplier',
      result: { ok: true, credited: amount, ledgerId },
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  });

  return { ok: true, credited: amount };
}

/** Кошелёк (аниқ сумма) + омбор + order + ledger + нақд қайтим — битта транзакция. */
function maxWalletDebit(balance, orderTotal) {
  const b = Number(balance) || 0;
  const t = Number(orderTotal) || 0;
  if (t <= 0 || b <= 0) return 0;
  return Math.min(b, t);
}

function inventoryCollectionForDecrementKind(kind) {
  const k = String(kind || '').toLowerCase();
  if (k === 'bread') return 'bread_products';
  if (k === 'extra') return 'extra_products';
  // `food` (`food_inventory`) — «Овқат» модули олиб ташланди (2026-10-11).
  // Чақирувчилар хатони ушлаб ўтказиб юборади (захира қайтариш/резерв).
  if (k === 'platform') return 'platform_products';
  throw new functions.https.HttpsError('invalid-argument', 'bad inventory kind');
}

/** Sotuvchi POS: narxni katalogdan olish (client unitPrice ishonchsiz). */
async function resolveSellerCatalogLine(kind, inventoryId) {
  const id = String(inventoryId || '').trim();
  if (!id) {
    throw new functions.https.HttpsError('invalid-argument', 'inventoryId kerak');
  }
  if (kind === 'bread') {
    const snap = await db.collection('bread_products').doc(id).get();
    if (!snap.exists) {
      throw new functions.https.HttpsError('not-found', `Non topilmadi: ${id}`);
    }
    const d = snap.data() || {};
    const typeRaw = String(d.type || 'tayyor').toLowerCase();
    const isReady = typeRaw === 'tayyor' || typeRaw === 'тайёр' || typeRaw === 'ready';
    const isYopish = typeRaw === 'yopish' || typeRaw === 'ёпиш';
    // POS: tayyor + ёпиш қолдиқлари (той — yo'q).
    if (!isReady && !isYopish) {
      throw new functions.https.HttpsError(
          'failed-precondition',
          'POS faqat tayyor yoki yopish non',
      );
    }
    if (isYopish) {
      const total = Number(d.totalStock) || 0;
      const sold = Number(d.soldToday) || 0;
      if (total <= 0 || total - sold <= 0) {
        throw new functions.https.HttpsError(
            'failed-precondition',
            'Yopish qoldiq zahirasi yo\'q',
        );
      }
    }
    const unitPrice = Math.trunc(Number(d.price || 0));
    if (!Number.isInteger(unitPrice) || unitPrice <= 0) {
      throw new functions.https.HttpsError('failed-precondition', `Narx yo'q: ${id}`);
    }
    return {
      unitPrice,
      name: String(d.name || id).trim() || id,
      emoji: String(d.emoji || '🫓'),
      unit: String(d.unit || 'dona'),
    };
  }
  throw new functions.https.HttpsError('invalid-argument', 'bad item kind');
}

/** Ochiq to'lanmagan buyurtmalar so'rovi — kunlik va bitta mahsulot reseti uchun bitta manba. */
function openUnpaidOrdersQuery() {
  return db.collection('orders')
      .where('paymentStatus', '==', 'unpaid')
      .limit(500);
}

/** To'lanmagan buyurtmalardan soldToday rezervini yig'ish. */
async function aggregateOpenOrderStockReservations() {
  const snap = await openUnpaidOrdersQuery().get();
  return stockReservationsFromOrderDocs(snap.docs);
}

/** `{ "<collection>__<id>": qty }` — ochiq to'lanmagan buyurtmalar rezervi. */
function stockReservationsFromOrderDocs(docs) {
  const reserved = {};
  for (const doc of docs) {
    const o = doc.data() || {};
    const fs = String(o.fulfillmentStatus || o.status || '').toLowerCase();
    if (['cancelled', 'canceled', 'completed', 'delivered', 'rejected'].includes(fs)) {
      continue;
    }
    const decs = Array.isArray(o.inventoryDecrements) ? o.inventoryDecrements : [];
    if (decs.length > 0) {
      for (let i = 0; i < decs.length; i += 1) {
        const c = decs[i] || {};
        const id = String(c.id || '').trim();
        const qty = Number(c.qty);
        if (!id || !Number.isFinite(qty) || qty <= 0) continue;
        let col;
        try {
          col = inventoryCollectionForDecrementKind(String(c.kind || ''));
        } catch (_) {
          continue;
        }
        const key = `${col}__${id}`;
        reserved[key] = (reserved[key] || 0) + qty;
      }
      continue;
    }
  }
  return reserved;
}

async function applyStockReservations(reserved) {
  const keys = Object.keys(reserved || {});
  if (keys.length === 0) return 0;
  let batch = db.batch();
  let writes = 0;
  let count = 0;
  for (let i = 0; i < keys.length; i += 1) {
    const key = keys[i];
    const qty = Number(reserved[key]) || 0;
    if (qty <= 0) continue;
    const sep = key.indexOf('__');
    if (sep < 1) continue;
    const col = key.slice(0, sep);
    const id = key.slice(sep + 2);
    batch.set(
        db.collection(col).doc(id),
        { soldToday: qty },
        { merge: true },
    );
    writes += 1;
    count += 1;
    if (writes >= 450) {
      await batch.commit();
      batch = db.batch();
      writes = 0;
    }
  }
  if (writes > 0) await batch.commit();
  return count;
}

// ══════════════════════════════════════
// POST-PAID ORDERS (буюртмада кошелёк ечилмайди)
// ══════════════════════════════════════

function legacyStatusFromFulfillment(fs) {
  if (fs === 'cancelled') return 'rejected';
  if (fs === 'completed') return 'delivered';
  if (fs === 'courier_picked' || fs === 'arrived') return 'in_delivery';
  if (fs === 'confirmed') return 'accepted';
  return 'new';
}

function assertCourierPhone(courierPhone) {
  const uid = digits(courierPhone);
  if (!uid || uid.length < 9) {
    throw new functions.https.HttpsError('invalid-argument', 'courierPhone');
  }
  return uid;
}

/**
 * Курьер ОЛА олмайдиган буюртма тури: мижоз ўзи олиб кетади (`pickup`,
 * `sellerMarkPickupReady` уни ҳам `status:'ready'` қилади) ёки дўконда
 * жойида сотилган (`pos`). Майдони йўқ эски буюртма — етказиш (ўзгармайди).
 * `courierListReadyOrders` ва `courierCreateRoute` — ЯГОНА манба (7-қоида).
 */
function isCourierExcludedFulfillment(od) {
  const mode = String((od && od.fulfillmentMode) || '');
  return mode === 'pickup' || mode === 'pos';
}

const courierAuth = makeCourierAuth({
  db, caps: capabilitiesModel, canonicalUid, HttpsError: functions.https.HttpsError,
});
const procurementCatalog = makeProcurementCatalog({ db, HttpsError: functions.https.HttpsError });

/**
 * Kuryer huquqi — FAQAT capability (D-12…D-16, D-CLEAN-1), ikki rejim
 * (`courier_auth.js`, ega qarori 2026-10-07):
 *   'new'    — yangi ish (marshrut, gilam/sut vazifasini olish):
 *              ishlaydigan holat (`trial` … `approved`);
 *   'finish' — qo'ldagi ishni tugatish: `suspended` ham (custody
 *              uzilmasin). Buyurtma amallarida qo'shimcha
 *              `courierAuth.assertOrderOnActiveRoute` shart.
 *
 * OLIB TASHLANDI (D-CLEAN-1): `couriers/{uid}` mavjudligi va
 * `users.role === 'courier'` zahiralari — ikkalasi ham klient o'ziga
 * yozishi mumkin bo'lgan manbalar edi (self_approval_rules.test.js).
 */
async function resolveAuthorizedCourierUid(courierPhone, mode = COURIER_AUTH_MODES.new) {
  return courierAuth.resolve(courierPhone, mode);
}

async function loadOrderOrThrow(orderId) {
  const id = String(orderId || '').trim();
  if (!id) {
    throw new functions.https.HttpsError('invalid-argument', 'orderId required');
  }
  const snap = await db.collection('orders').doc(id).get();
  if (!snap.exists) {
    throw new functions.https.HttpsError('not-found', 'order not found');
  }
  return { ref: snap.ref, data: snap.data() || {}, id };
}

function orderRefOrThrow(orderId) {
  const id = String(orderId || '').trim();
  if (!id) {
    throw new functions.https.HttpsError('invalid-argument', 'orderId required');
  }
  return db.collection('orders').doc(id);
}

/** Buyurtmani TRANZAKSIYA ichida o'qiydi (read → check → write bitta atomda, 22-qoida). */
async function getOrderInTxOrThrow(t, ref) {
  const snap = await t.get(ref);
  if (!snap.exists) {
    throw new functions.https.HttpsError('not-found', 'order not found');
  }
  return snap.data() || {};
}

function paymentLinesTotal(lines) {
  let sum = 0;
  for (let i = 0; i < lines.length; i += 1) {
    const a = parseInt(String(lines[i].amount ?? 0), 10);
    if (Number.isFinite(a) && a > 0) sum += a;
  }
  return sum;
}

function resolvePaymentMethod(lines) {
  const kinds = new Set();
  for (let i = 0; i < lines.length; i += 1) {
    kinds.add(String(lines[i].kind || '').toLowerCase());
  }
  if (kinds.size > 1) return 'mixed';
  if (kinds.has('product')) return 'product';
  if (kinds.has('wallet')) return 'wallet';
  if (kinds.has('card')) return 'card';
  return 'cash';
}

/**
 * Платформа дўкони: нарх `platform_products` дан (клиент нархи эътиборсиз).
 *
 * ЯГОНА НАРХ (эга 2026-11-28: поғоналар бизнес қоида сифатида олиб ташланган) —
 * `platformPricing.platformUnitPrice` = маҳсулот `price`, миқдордан қатъи назар.
 * T-3 (эга 2026-11-28): нарх версиясини СЕРВЕР танлайди
 * (`platformPricing.SERVER_PRICING_VERSION`); клиент `pricingVersion` эътиборсиз —
 * фақат диагностика логи. Натижада `pricingVersion` қайтади (буюртмага ёзилади).
 */
async function repricePlatformOrderFromCatalog(itemsIn, clientPricingVersion) {
  const pricingVersion = platformPricing.SERVER_PRICING_VERSION;
  if (clientPricingVersion !== undefined && clientPricingVersion !== null
      && Number(clientPricingVersion) !== pricingVersion) {
    console.warn(JSON.stringify({
      action: 'repricePlatformOrder', result: 'overridden', errorCode: 'PRICING_VERSION_CLIENT_IGNORED',
      clientPricingVersion: String(clientPricingVersion).slice(0, 8), serverPricingVersion: pricingVersion,
    }));
  }
  const raw = Array.isArray(itemsIn) ? itemsIn : [];
  if (raw.length < 1 || raw.length > 40) {
    throw new functions.https.HttpsError('invalid-argument', 'items 1..40');
  }
  const items = [];
  const decrements = [];
  let total = 0;
  for (let i = 0; i < raw.length; i += 1) {
    const it = raw[i] || {};
    const productId = String(it.productId || it.inventoryId || '').trim();
    const qty = Math.trunc(Number(it.qty));
    if (!productId) {
      throw new functions.https.HttpsError(
          'invalid-argument', `items[${i}]: productId required`);
    }
    if (!Number.isFinite(qty) || qty <= 0 || qty > 500) {
      throw new functions.https.HttpsError(
          'invalid-argument', `items[${i}]: bad qty`);
    }
    const snap = await db.collection('platform_products').doc(productId).get();
    if (!snap.exists) {
      throw new functions.https.HttpsError(
          'not-found', `Маҳсулот топилмади: ${productId}`);
    }
    const d = snap.data() || {};
    // «AVA Супермаркет» таклифи (эга 2026-11-20): фақат `placeSupermarketOrder` орқали (каср миқдор,
    // тортиш ушлаши, stock) — эски йўл бутун сон/поғона нархи билан олмасин.
    if (String(d.smGroupId || '').trim() !== '') {
      console.warn(JSON.stringify({
        action: 'placeOrderPostPaid', result: 'rejected', errorCode: 'SUPERMARKET_PRODUCT_USE_SUPERMARKET', productId,
      }));
      throw new functions.https.HttpsError('failed-precondition',
          'Бу маҳсулот «AVA Супермаркет» бўлимида сотилади. Иловани янгиланг.', {
            code: 'SUPERMARKET_PRODUCT_USE_SUPERMARKET',
            productId,
            messages: {
              uz_Cyrl: 'Бу маҳсулот «AVA Супермаркет» бўлимида сотилади. Иловани янгиланг.',
              uz_Latn: 'Bu mahsulot «AVA Supermarket» bölimida sotiladi. Ilovani yangilang.',
              ru: 'Этот товар продаётся в разделе «AVA Супермаркет». Обновите приложение.',
            },
          });
    }
    // Каталогдаги барча маҳсулотлар буюртма қилиниши мумкин (active чекловсиз).
    const unitPrice = platformPricing.platformUnitPrice(d);
    if (!Number.isInteger(unitPrice) || unitPrice <= 0) {
      throw new functions.https.HttpsError(
          'failed-precondition', `Нарх йўқ: ${productId}`);
    }
    const totalStock = Number(d.totalStock) || 0;
    if (totalStock > 0) {
      const sold = Number(d.soldToday) || 0;
      const remaining = totalStock - sold;
      if (remaining + 1e-9 < qty) {
        throw new functions.https.HttpsError(
            'failed-precondition',
            `${d.name || productId}: керак ${qty}, қолди ${remaining}`,
        );
      }
    }
    const lineTotal = Math.round(unitPrice * qty);
    total += lineTotal;
    const name = String(d.name || productId).trim() || productId;
    const unit = String(d.unit || it.unit || 'дона');
    items.push({
      name,
      price: unitPrice,
      qty,
      unit,
      total: lineTotal,
      productId,
      inventoryId: productId,
      // Рағбат туркуми (эга 2026-11-02: шина, мой, аккумулятор, суғурта…) — админ маҳсулотда белгилайди.
      incentiveCategory: incentivesCore.normCategory(d.incentiveCategory),
    });
    decrements.push({
      kind: 'platform',
      id: productId,
      qty,
      label: name,
    });
  }
  if (total <= 0) {
    throw new functions.https.HttpsError('invalid-argument', 'invalid order total');
  }
  return { items, total, decrements, pricingVersion };
}

function breadTypeNorm(raw) {
  const t = String(raw || 'tayyor').toLowerCase().trim();
  if (t === 'ёпиш' || t === 'yopish') return 'yopish';
  if (t === 'той' || t === 'toy') return 'toy';
  if (t === 'тайёр' || t === 'tayyor' || t === 'ready') return 'tayyor';
  return t;
}

function breadUnitPriceFromDoc(d, prices) {
  const direct = Math.trunc(Number(d.price || 0));
  if (Number.isInteger(direct) && direct > 0) return direct;
  const key = String(d.priceKey || '').trim();
  if (key && prices && prices[key] != null) {
    const fromKey = Math.trunc(Number(prices[key]));
    if (Number.isInteger(fromKey) && fromKey > 0) return fromKey;
  }
  return 0;
}

function breadFlourMilkCost(d, count, prices) {
  const flourG = Number(d.flourG) > 0 ? Number(d.flourG) : 300;
  const ratio = Number(d.milkRatio);
  const milkMl = Number(d.milkMl) > 0
      ? Number(d.milkMl)
      : Math.round((Number.isFinite(ratio) && ratio > 0 ? ratio : 0.575) * flourG);
  const flourPrice = Math.trunc(Number((prices && prices.flour_price) || 8000)) || 8000;
  const milkPrice = Math.trunc(Number((prices && prices.milk_price) || 7000)) || 7000;
  const n = Math.max(1, Math.trunc(count));
  return Math.round((flourG / 1000) * flourPrice * n)
      + Math.round((milkMl / 1000) * milkPrice * n);
}

function breadExtraDiscount(d, qty) {
  if (!(qty > 0) || d.bonusEnabled !== true) return 0;
  const threshold = Math.trunc(Number(d.bonusThreshold || 0));
  const bonusQty = Math.trunc(Number(d.bonusQty || 0));
  const bonusPercent = Math.trunc(Number(d.bonusPercent || 0));
  const price = Math.trunc(Number(d.price || 0));
  if (threshold <= 0 || bonusQty <= 0 || bonusPercent <= 0 || price <= 0) return 0;
  if (qty + 1e-9 < threshold) return 0;
  const discounted = bonusQty > qty ? Math.floor(qty) : bonusQty;
  return Math.round(price * discounted * (bonusPercent / 100));
}

/**
 * Bread буюртма: нарх bread_products + extra_products + settings/prices дан.
 * Client price/total e'tiborsiz. flourMilk faqat 'ours'|'yours' (mijoz tanlovi).
 */
async function repriceBreadOrderFromCatalog(orderBase) {
  const rawItems = Array.isArray(orderBase.items) ? orderBase.items : [];
  const rawExtras = Array.isArray(orderBase.extras) ? orderBase.extras : [];
  if (rawItems.length < 1 && rawExtras.length < 1) {
    throw new functions.https.HttpsError('invalid-argument', 'items or extras required');
  }
  if (rawItems.length > 40 || rawExtras.length > 40) {
    throw new functions.https.HttpsError('invalid-argument', 'too many lines');
  }

  const pricesSnap = await db.collection('settings').doc('prices').get();
  const prices = pricesSnap.exists ? (pricesSnap.data() || {}) : {};
  const saltUnit = Math.trunc(Number(prices.salt_yeast_unit || prices.saltYeastUnit || 50)) || 50;

  const items = [];
  const decrements = [];
  let breadSum = 0;
  let yopishToyCount = 0;
  let cartHadYopish = false;

  for (let i = 0; i < rawItems.length; i += 1) {
    const it = rawItems[i] || {};
    const fid = String(it.firestoreId || it.productId || '').trim();
    const count = Math.trunc(Number(it.count ?? it.qty ?? 0));
    if (!fid) {
      throw new functions.https.HttpsError(
          'invalid-argument', `items[${i}]: firestoreId required`);
    }
    if (!Number.isFinite(count) || count < 1 || count > 200) {
      throw new functions.https.HttpsError(
          'invalid-argument', `items[${i}]: bad count`);
    }
    const snap = await db.collection('bread_products').doc(fid).get();
    if (!snap.exists) {
      throw new functions.https.HttpsError('not-found', `Non topilmadi: ${fid}`);
    }
    const d = snap.data() || {};
    const type = breadTypeNorm(d.type);
    const unitPrice = breadUnitPriceFromDoc(d, prices);
    if (!Number.isInteger(unitPrice) || unitPrice <= 0) {
      throw new functions.https.HttpsError(
          'failed-precondition', `Narx yo'q: ${fid}`);
    }

    const flourMilkRaw = String(it.flourMilk || 'ours').toLowerCase();
    const flourMilk = (type === 'yopish' || type === 'toy')
        ? (flourMilkRaw === 'yours' ? 'yours' : 'ours')
        : 'none';

    const baseLineTotal = unitPrice * count;
    let fmCost = 0;
    if ((type === 'yopish' || type === 'toy') && flourMilk === 'ours') {
      fmCost = breadFlourMilkCost(d, count, prices);
    }
    const lineTotal = baseLineTotal + fmCost;
    breadSum += lineTotal;

    if (type === 'yopish' || type === 'toy') {
      yopishToyCount += count;
    }
    if (type === 'yopish') cartHadYopish = true;

    // Inventory: faqat tayyor (ready) — client bilan bir xil.
    if (type === 'tayyor') {
      decrements.push({
        kind: 'bread',
        id: fid,
        qty: count,
        label: String(d.name || fid).trim() || fid,
      });
    }

    const typeOut = type === 'yopish' ? 'ёпиш' : (type === 'toy' ? 'той' : 'тайёр');
    items.push({
      id: it.id != null ? it.id : fid,
      firestoreId: fid,
      emoji: String(d.emoji || it.emoji || '🫓'),
      name: String(d.name || fid).trim() || fid,
      count,
      type: typeOut,
      flourMilk,
      price: unitPrice,
      baseLineTotal,
      ...(fmCost > 0 ? { flourMilkCost: fmCost } : {}),
      lineTotal,
    });
  }

  const extras = [];
  let extrasSum = 0;
  for (let i = 0; i < rawExtras.length; i += 1) {
    const it = rawExtras[i] || {};
    const fid = String(it.firestoreId || '').trim();
    const qty = Number(it.count ?? it.qty ?? 0);
    if (!fid) {
      throw new functions.https.HttpsError(
          'invalid-argument', `extras[${i}]: firestoreId required`);
    }
    if (!Number.isFinite(qty) || qty <= 0 || qty > 500) {
      throw new functions.https.HttpsError(
          'invalid-argument', `extras[${i}]: bad qty`);
    }
    const snap = await db.collection('extra_products').doc(fid).get();
    if (!snap.exists) {
      throw new functions.https.HttpsError('not-found', `Qo'shimcha topilmadi: ${fid}`);
    }
    const d = snap.data() || {};
    const unitPrice = Math.trunc(Number(d.price || 0));
    if (!Number.isInteger(unitPrice) || unitPrice <= 0) {
      throw new functions.https.HttpsError(
          'failed-precondition', `Narx yo'q: ${fid}`);
    }
    const discount = breadExtraDiscount(d, qty);
    const lineTotal = Math.max(0, Math.round(unitPrice * qty) - discount);
    extrasSum += lineTotal;
    decrements.push({
      kind: 'extra',
      id: fid,
      qty,
      label: String(d.name || fid).trim() || fid,
    });
    extras.push({
      emoji: String(d.emoji || it.emoji || ''),
      caption: String(d.caption || it.caption || ''),
      name: String(d.name || fid).trim() || fid,
      count: qty,
      unit: String(d.unit || it.unit || 'dona'),
      firestoreId: fid,
      ...(discount > 0 ? {
        bonusDiscount: discount,
        bonusPercent: Math.trunc(Number(d.bonusPercent || 0)),
      } : {}),
      total: lineTotal,
    });
  }

  const saltYeastCost = yopishToyCount * saltUnit;
  const total = breadSum + extrasSum + saltYeastCost;
  if (!Number.isFinite(total) || total <= 0) {
    throw new functions.https.HttpsError('invalid-argument', 'invalid order total');
  }

  return {
    items,
    extras,
    saltYeastCost,
    cartHadYopishBread: cartHadYopish,
    total,
    decrements,
  };
}

/**
 * AVA дўкони (`platform`) етказиб бериш ҳақи — ЯГОНА манба `settings/app`:
 * `platformDeliveryFeePercent` (0..100, admin `adminSetPlatformDeliveryFeePercent`)
 * ва `platformDeliveryFeeVersion` (йўқ бўлса 0 — эски созлама).
 *
 * 9-қоида: hardcode fallback ЙЎҚ (аввал 5 % эди) — фоиз созланмаган ёки бузуқ
 * бўлса буюртма `TARIFF_NOT_CONFIGURED` билан рад этилади (fail closed,
 * `restaurant_delivery_tariff.js` / `local_taxi` билан бир хил).
 * 8-қоида: float йўқ — фоиз базис пунктга (bps) ўгирилади ва бутун сонда
 * яхлитланади: `floor((itemsTotal × bps + 5000) / 10000)` — мусбат бутун
 * сонлар учун аввалги `Math.round(itemsTotal × pct / 100)` билан АЙНАН тенг.
 */
function platformDeliveryFeeFromSettings(settings, itemsTotal) {
  // T-1 (ega 2026-11-28): қоида ЯГОНА манбада — `platform_delivery_fee.js` (жонли семантика айнан).
  const cfg = platformDeliveryFee.feeConfigFromApp(settings);
  if (!cfg) {
    console.error(JSON.stringify({
      action: 'placeOrderPostPaid', result: 'denied', errorCode: platformDeliveryFee.TARIFF_NOT_CONFIGURED,
      reason: 'platformDeliveryFeePercent missing/invalid',
    }));
    throw new functions.https.HttpsError('failed-precondition', platformDeliveryFee.TARIFF_NOT_CONFIGURED,
        { code: platformDeliveryFee.TARIFF_NOT_CONFIGURED });
  }
  const fee = platformDeliveryFee.feeOf(Number(itemsTotal) || 0, cfg.bps);
  return { percent: cfg.percent, bps: cfg.bps, fee, version: cfg.version };
}

/** Буюртма + омбор; bread/platform нарх каталогдан; ҳамён (ixtiyoriy) ledger орқали. */
exports.placeOrderPostPaid = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Authentication required');
  }

  const userPhone = String(data.userPhone || '');
  const idempotencyKey = String(data.idempotencyKey || '').trim();
  const orderBase = data.orderBase && typeof data.orderBase === 'object' ? data.orderBase : null;
  const decrementsIn = Array.isArray(data.decrements) ? data.decrements : [];

  if (!idempotencyKey) {
    throw new functions.https.HttpsError('invalid-argument', 'idempotencyKey required');
  }
  if (!orderBase) {
    throw new functions.https.HttpsError('invalid-argument', 'orderBase required');
  }

  const callerUid = canonicalUid(callerPhone(context));
  const orderPhone = canonicalUid(
    String(data.phone || orderBase.phone || orderBase.userPhone || userPhone),
  );
  if (!callerUid || !orderPhone || callerUid !== orderPhone) {
    throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
  }

  const orderType = String(orderBase.type || '');
  // «Овқат» модули олиб ташланди (эга, 2026-10-11), ўрнига кафе-ресторанлар.
  // Эски APK'лар ҳам `food` буюртма яратолмасин.
  if (orderType === 'food') {
    console.warn(JSON.stringify({
      action: 'placeOrderPostPaid',
      result: 'rejected',
      errorCode: 'FOOD_MODULE_REMOVED',
      callerTail: callerUid.slice(-4),
    }));
    throw new functions.https.HttpsError(
        'failed-precondition',
        'Овқат бўлими ёпилди. Кафе-ресторанлар бўлимидан буюртма беринг.',
        { code: 'FOOD_MODULE_REMOVED' });
  }
  if (orderType !== 'bread' && orderType !== 'platform') {
    throw new functions.https.HttpsError(
        'invalid-argument', 'orderBase.type must be bread or platform');
  }

  // Ҳамён эгаси — ФАҚАТ token телефони (callerUid). Аввал ҳамён клиент
  // юборган `userPhone` бўйича ечиларди, текширув эса `phone` бўйича эди —
  // бегона рақам юбориб бировнинг ҳамёнидан тўлаш мумкин эди (ҳамён
  // аудити 2026-10-07, K-1). `userPhone` энди эгани белгиламайди.
  if (userPhone && canonicalUid(userPhone) !== callerUid) {
    console.warn(JSON.stringify({
      action: 'placeOrderPostPaid',
      errorCode: 'USER_PHONE_MISMATCH_IGNORED',
      callerTail: callerUid.slice(-4),
      sentTail: digits(userPhone).slice(-4),
    }));
  }
  const uid12 = callerUid;
  // Эски 9 хонали `users` ҳужжати ҳам token эгасиники. Бекор қилишдаги
  // қайтим энди телефондан эмас, буюртмадаги `walletUserDocId`дан (O-18) —
  // шу сабабли 9 хонали ҳужжатга ўтиш хавфсиз.
  const uid9 = uid12.length === 12 && uid12.startsWith('998') ? uid12.slice(3) : uid12;
  let userRef = db.collection('users').doc(uid12);
  let userCheck = await userRef.get();
  if (!userCheck.exists && uid9 !== uid12) {
    userRef = db.collection('users').doc(uid9);
    userCheck = await userRef.get();
  }
  if (!userCheck.exists) {
    throw new functions.https.HttpsError('not-found', 'user not found');
  }

  const idemRef = db.collection('wallet_idempotency').doc(idempotencyKey);
  const existing = await idemRef.get();
  if (existing.exists) {
    return existing.data().result || { ok: true, duplicate: true };
  }

  // Bread/platform: server-side narx (client total/price e'tiborsiz).
  let pricedItems = Array.isArray(orderBase.items) ? orderBase.items : [];
  let pricedExtras = Array.isArray(orderBase.extras) ? orderBase.extras : null;
  let serverSaltYeast = null;
  let serverHadYopish = null;
  let serverTotal = parseInt(String(orderBase.total || 0), 10);
  let catalogDecs = null;
  let platformItemsTotal = null;
  let platformDeliveryFee = null;
  let platformDeliveryFeePercent = null;
  let platformDeliveryFeeVersion = null;
  // T-3: platform buyurtma narx versiyasi — SERVER tanlaydi (repricePlatformOrderFromCatalog).
  let platformPricingVersion = null;
  if (orderType === 'bread') {
    const priced = await repriceBreadOrderFromCatalog(orderBase);
    pricedItems = priced.items;
    pricedExtras = priced.extras;
    serverSaltYeast = priced.saltYeastCost;
    serverHadYopish = priced.cartHadYopishBread;
    serverTotal = priced.total;
    catalogDecs = priced.decrements;
  } else if (orderType === 'platform') {
    const priced = await repricePlatformOrderFromCatalog(
        orderBase.items, orderBase.pricingVersion);
    pricedItems = priced.items;
    serverTotal = priced.total;
    catalogDecs = priced.decrements;
    platformPricingVersion = priced.pricingVersion;
    const appSettings = await db.collection('settings').doc('app').get();
    const fee = platformDeliveryFeeFromSettings(appSettings.data() || {}, serverTotal);
    platformItemsTotal = serverTotal;
    platformDeliveryFeePercent = fee.percent;
    platformDeliveryFeeVersion = fee.version;
    platformDeliveryFee = fee.fee;
    serverTotal = platformItemsTotal + platformDeliveryFee;
  } else if (!Number.isFinite(serverTotal) || serverTotal <= 0) {
    throw new functions.https.HttpsError('invalid-argument', 'invalid order total');
  }

  const orderRef = db.collection('orders').doc();
  const module = ledgerModuleOfOrder(orderType);
  const agg = {};
  const decSource = catalogDecs || decrementsIn;
  for (let i = 0; i < decSource.length; i += 1) {
    const c = decSource[i] || {};
    const id = String(c.id || '').trim();
    const qty = Number(c.qty);
    if (!id || !Number.isFinite(qty) || qty <= 0) continue;
    const col = inventoryCollectionForDecrementKind(String(c.kind || ''));
    const key = `${col}__${id}`;
    if (!agg[key]) {
      agg[key] = { col, id, qty: 0, label: String(c.label || id) };
    }
    agg[key].qty += qty;
  }

  let txDuplicate = null;
  const result = await db.runTransaction(async (t) => {
    const idemSnap = await t.get(idemRef);
    if (idemSnap.exists) {
      txDuplicate = idemSnap.data().result;
      return null;
    }

    const grossTotal = serverTotal;
    if (!Number.isFinite(grossTotal) || grossTotal <= 0) {
      throw new functions.https.HttpsError('invalid-argument', 'invalid order total');
    }

    // Рағбат (эга 2026-11-02): фақат AVA дўкони, мижоз рози бўлса (useIncentive), маҳсулот суммасидан,
    // грант улуш чегараси ва туркумлари бўйича. Сумма буюртмани КАМАЙТИРАДИ — `total` нетто.
    // Грантлар — ЁЗИШДАН ОЛДИН ўқилади (транзакция қоидаси).
    const incentiveUid = canonicalUid(callerUid);
    let incentiveGrants = [];
    let incentivePlan = { total: 0, perGrant: [] };
    if (orderType === 'platform' && orderBase.useIncentive === true) {
      incentiveGrants = await incentivesCore.readActiveGrantsInTx(t, db, incentiveUid);
      // «AVA оилавий бонус» (эга 2026-12-24 D5): ≤50% — буюртма бўйича, энг кам буюртма — конфигдан (машина бонуси шу ерда).
      const fbRules = await familyBonusModule.readSpendRules((ref) => t.get(ref), db, incentiveUid,
          (await t.get(db.collection('users').doc(incentiveUid))).data());
      incentivePlan = familyBonusModule.planWithRules(
          incentiveGrants,
          pricedItems.map((it) => ({ category: it.incentiveCategory, total: it.total })),
          Date.now(), fbRules, platformItemsTotal || 0);
      if (incentivePlan.total > (platformItemsTotal || 0)) {
        throw new functions.https.HttpsError('internal', 'INCENTIVE_PLAN_INVALID');
      }
    }
    const orderTotal = grossTotal - incentivePlan.total;

    const invKeys = Object.keys(agg);
    const invSnaps = {};
    for (let i = 0; i < invKeys.length; i += 1) {
      const row = agg[invKeys[i]];
      invSnaps[invKeys[i]] = await t.get(db.collection(row.col).doc(row.id));
    }

    const userSnap = await t.get(userRef);
    const userData = userSnap.data() || {};
    const userAddr = userData.address;
    const prevBalance = parseInt(String(userData.bonusBalance ?? 0), 10) || 0;

    const failures = [];
    for (let i = 0; i < invKeys.length; i += 1) {
      const row = agg[invKeys[i]];
      const snap = invSnaps[invKeys[i]];
      const need = row.qty;
      if (!snap.exists) continue;
      const d = snap.data() || {};
      const total = Number(d.totalStock) || 0;
      const sold = Number(d.soldToday) || 0;
      if (total <= 0) continue;
      const remaining = total - sold;
      if (remaining + 1e-9 < need) {
        failures.push(`${row.label}: керак ${need}, қолди ${remaining}`);
      }
    }
    if (failures.length > 0) {
      throw new functions.https.HttpsError('failed-precondition', failures.join('; '));
    }

    // Ҳамён opt-in: фақат useWallet===true + аниқ balanceApplied (default 0).
    // Silent max debit йўқ — келажакдаги барча placeOrderPostPaid хизматлари учун.
    const maxWallet = maxWalletDebit(prevBalance, orderTotal);
    const useWallet = orderBase.useWallet === true;
    let requested = parseInt(String(orderBase.balanceApplied ?? 0), 10);
    if (!Number.isFinite(requested) || requested < 0) requested = 0;
    const walletDebit = useWallet ? Math.min(Math.floor(requested), maxWallet) : 0;
    const cashDue = orderTotal - walletDebit;
    if (orderTotal <= 0 && incentivePlan.total <= 0) {
      throw new functions.https.HttpsError('invalid-argument', 'invalid order total');
    }

    const bonusCtx = walletDebit > 0
      ? await settlementLedger.prepareBonusInTx(t, db, userRef.id, { idempotencyKey })
      : null;

    for (let i = 0; i < invKeys.length; i += 1) {
      const row = agg[invKeys[i]];
      const snap = invSnaps[invKeys[i]];
      const ref = db.collection(row.col).doc(row.id);
      const need = row.qty;
      if (!snap.exists) {
        t.set(ref, { totalStock: 0, soldToday: need });
        continue;
      }
      t.update(ref, { soldToday: admin.firestore.FieldValue.increment(need) });
    }

    if (walletDebit > 0 && bonusCtx) {
      const nextBalance = prevBalance - walletDebit;
      if (nextBalance < 0) {
        throw new functions.https.HttpsError('failed-precondition', 'insufficient_balance');
      }
      t.set(userRef, {
        bonusBalance: nextBalance,
        balanceUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
      }, { merge: true });
      settlementLedger.commitBonusInTx(t, bonusCtx, {
        delta: -walletDebit,
        kind: 'order_wallet',
        refType: 'order',
        refId: orderRef.id,
        meta: { module, orderTotal, walletDebit, cashDue },
        postedBy: userRef.id,
        postedRole: 'client',
      });
      const ledgerId = userRef.collection('wallet_ledger').doc().id;
      t.set(userRef.collection('wallet_ledger').doc(ledgerId), {
        type: 'purchase_debit',
        amount: -walletDebit,
        module,
        refType: 'order',
        refId: orderRef.id,
        meta: { orderTotal, cashDue, roundingStep: 1 },
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
        createdBy: 'client',
      });
    }

    if (incentivePlan.total > 0) {
      incentivesCore.applyIncentiveSpendInTx(t, db, admin, {
        uid: incentiveUid, grants: incentiveGrants, plan: incentivePlan, orderId: orderRef.id,
      });
    }

    const inventoryDecrements = Object.keys(agg).map((k) => ({
      kind: agg[k].col === 'bread_products'
          ? 'bread'
          : (agg[k].col === 'extra_products' ? 'extra' : 'platform'),
      id: agg[k].id,
      qty: agg[k].qty,
      label: agg[k].label,
    }));

    const paymentStatus = cashDue <= 0 ? 'paid' : 'unpaid';
    const clampStr = (v, max) => String(v || '').trim().slice(0, max);
    const orderPayload = {
      type: orderType,
      userName: clampStr(orderBase.userName, 80),
      userPhone: callerUid,
      address: clampStr(orderBase.address, 300),
      phone: callerUid,
      items: pricedItems,
      inventoryDecrements,
      total: orderTotal,
      balanceApplied: walletDebit,
      // Қайтим айнан шу ҳужжатга (O-18) — телефондан қайта тахмин эмас.
      ...(walletDebit > 0 ? { walletUserDocId: userRef.id } : {}),
      cashDue,
      cashPaid: 0,
      status: 'new',
      fulfillmentStatus: 'pending',
      paymentStatus,
      fulfillmentMode: (String(orderBase.fulfillmentMode || '') === 'pickup')
          ? 'pickup'
          : 'delivery',
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      statusUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
    };
    if (orderBase.note != null || orderBase.comment != null) {
      orderPayload.note = clampStr(orderBase.note || orderBase.comment, 500);
    }
    if (paymentStatus === 'paid') {
      // Тўлиқ рағбат билан қопланган (ҳамёнсиз) — 'incentive'.
      orderPayload.paymentMethod = walletDebit > 0 ? 'wallet' : 'incentive';
      orderPayload.paidAmount = orderTotal;
      orderPayload.paidAt = admin.firestore.FieldValue.serverTimestamp();
    }
    if (orderType === 'bread') {
      if (Array.isArray(pricedExtras)) {
        orderPayload.extras = pricedExtras;
      }
      if (serverSaltYeast != null && serverSaltYeast > 0) {
        orderPayload.saltYeastCost = serverSaltYeast;
      }
      if (serverHadYopish === true) {
        orderPayload.cartHadYopishBread = true;
      }
    }
    if (orderType === 'platform') {
      if (platformItemsTotal != null) {
        orderPayload.itemsTotal = platformItemsTotal;
      }
      if (platformDeliveryFee != null) {
        orderPayload.deliveryFee = platformDeliveryFee;
      }
      if (platformDeliveryFeePercent != null) {
        orderPayload.deliveryFeePercent = platformDeliveryFeePercent;
      }
      if (platformDeliveryFeeVersion != null) {
        // 9-қоида: қайси % версияси билан ҳисобланганини сақлаймиз.
        orderPayload.deliveryFeeVersion = platformDeliveryFeeVersion;
      }
      if (incentivePlan.total > 0) {
        // Брутто (маҳсулот + етказиш) ва AVA рағбати; `total` — мижоз тўлайдиган нетто.
        orderPayload.grossTotal = grossTotal;
        orderPayload.incentiveApplied = incentivePlan.total;
        orderPayload.incentiveUid = incentiveUid;
        orderPayload.incentiveGrants = incentivePlan.perGrant;
      }
      // 9-қоида: буюртма қайси нарх қоидаси билан ҳисобланганини сақлайди —
      // қоида кейин ўзгарса, эски буюртма нархи «кўчиб» кетмасин.
      // T-3 (эга 2026-11-28): версия клиентдан эмас — сервер ҳисоблаган қиймат.
      if (orderType === 'platform') {
        orderPayload.pricingVersion = platformPricingVersion;
      }
    }
    Object.assign(orderPayload, geoReportStamp(userData));
    let lat = orderBase.lat != null && orderBase.lat !== '' ? Number(orderBase.lat) : null;
    let lng = orderBase.lng != null && orderBase.lng !== '' ? Number(orderBase.lng) : null;
    if ((lat == null || lng == null) && userAddr && typeof userAddr === 'object') {
      if (lat == null && userAddr.lat != null) lat = Number(userAddr.lat);
      if (lng == null && userAddr.lng != null) lng = Number(userAddr.lng);
    }
    if (
      lat != null && lng != null &&
      Number.isFinite(lat) && Number.isFinite(lng) &&
      (Math.abs(lat) > 1e-6 || Math.abs(lng) > 1e-6)
    ) {
      orderPayload.lat = lat;
      orderPayload.lng = lng;
    }

    t.set(orderRef, orderPayload);
    const out = {
      ok: true,
      orderId: orderRef.id,
      total: orderTotal,
      useWallet,
      walletDebit,
      balanceApplied: walletDebit,
      cashDue,
      paymentStatus,
      incentiveApplied: incentivePlan.total,
    };
    t.set(idemRef, {
      type: 'placeOrderPostPaid',
      result: out,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    return out;
  });

  if (txDuplicate) return txDuplicate;
  return result;
});

/**
 * Буюртмани бекор қилиш ядроси (захира + ҳамён қайтариш) — мижоз бекори
 * (`customerCancelOrder`) ва админ рад этиши (`adminSetOrderStatus` →
 * `rejected`) учун ЯГОНА манба. Аввал админ рад этганда ҳамёндан олинган
 * `balanceApplied` қайтмасди, захира эса фақат ярим тундаги reset'да
 * қайтарди.
 *
 * Firestore транзакцияси барча ўқишни ёзишдан ОЛДИН талаб қилади. Аввалги
 * кодда захира ҳужжати янгилангандан кейин мижоз ва ledger ҳужжатлари
 * ўқиларди — захираси ҳисобланадиган маҳсулотли буюртмада бекор қилиш
 * «reads before writes» хатоси билан йиқиларди. Шунинг учун икки фаза:
 * `prepareOrderCancelInTx` (фақат ўқиш) → `commitOrderCancelInTx` (фақат
 * ёзиш), ledger'нинг prepare/commit жуфти каби.
 *
 * Ledger калити иккала йўл учун битта (`order_cancel_refund_{orderId}`) —
 * буюртма бекор/рад ҳолатини транзакция ичида текшириш асосий ҳимоя, калит
 * эса иккинчи қаватли idempotency.
 */
function orderCancelRefundKey(orderId) {
  return `order_cancel_refund_${orderId}`;
}

/**
 * Ҳамёндан АЙНАН қайси `users` ҳужжати ечилган — телефондан тахмин эмас.
 * 1) `placeOrderPostPaid` буюртмага ёзган `walletUserDocId`;
 * 2) эски буюртма: ечиш журнали (`kind: order_wallet`) — дебетланган
 *    `passenger_credit:{id}`. K-1 тузатилгунча бошқанинг ҳамёнидан ечилган
 *    буюртмада қайтим буюртма эгасига эмас, ечилган ҳамёнга қайтади.
 * Топилмаса '' — чақирувчи телефон шаклларига ўтади. Фақат `refId` бўйича
 * сўров (битта майдон индекси), `kind` кодда фильтрланади.
 */
async function debitedWalletDocIdInTx(t, orderId, od) {
  const stored = String(od.walletUserDocId || '').trim();
  if (stored) return stored;
  const js = await t.get(db.collection(settlementLedger.COL_JOURNAL)
      .where('refId', '==', orderId).limit(20));
  for (const d of js.docs) {
    const e = d.data() || {};
    if (e.kind !== 'order_wallet') continue;
    for (const l of e.legs || []) {
      if (String(l.account || '').startsWith('passenger_credit:') && (l.dr || 0) > 0) {
        return settlementLedger.ownerUidOf(l.account);
      }
    }
  }
  return '';
}

async function prepareOrderCancelInTx(t, orderRef, od) {
  const decs = Array.isArray(od.inventoryDecrements) ? od.inventoryDecrements : [];
  const inv = [];
  for (let i = 0; i < decs.length; i += 1) {
    const c = decs[i] || {};
    const id = String(c.id || '').trim();
    const qty = Number(c.qty);
    if (!id || !Number.isFinite(qty) || qty <= 0) continue;
    let col;
    try {
      col = inventoryCollectionForDecrementKind(String(c.kind || ''));
    } catch (_) {
      continue;
    }
    inv.push({ ref: db.collection(col).doc(id), qty });
  }
  const invSnaps = await Promise.all(inv.map((r) => t.get(r.ref)));
  // Рағбат (эга 2026-11-02) — грантга қайтади, ҳамёнга эмас. Ўқиш — шу ерда (ёзишдан олдин).
  const incentiveCtx = await incentivesCore.prepareIncentiveRefundInTx(t, db, orderRef.id, od);

  const walletRefund = Math.max(0, Math.trunc(Number(od.balanceApplied || 0)));
  let customerRef = null;
  let customerSnap = null;
  let bonusCtx = null;
  const rawPhone = String(od.userPhone || od.phone || '');
  const phoneDigitsOnly = digits(rawPhone);
  if (walletRefund > 0) {
    // Ҳужжат id шакллари: каноник 12 хона, хом рақам ва эски 9 хона.
    // Аввал `userPhone` 12 хонали, `users` ҳужжати эса эски 9 хонали
    // бўлса қайтариш ЖИМГИНА ўтказиб юбориларди, буюртма барибир бекор
    // бўларди (ҳамён аудити O-18).
    const uid12 = canonicalUid(rawPhone);
    const exactId = await debitedWalletDocIdInTx(t, orderRef.id, od);
    const candidates = exactId ? [exactId] : [...new Set([
      uid12,
      phoneDigitsOnly,
      uid12.length === 12 && uid12.startsWith('998') ? uid12.slice(3) : '',
    ].filter((id) => id.length >= 9))];
    for (const id of candidates) {
      const ref = db.collection('users').doc(id);
      const snap = await t.get(ref);
      if (snap.exists) {
        customerRef = ref;
        customerSnap = snap;
        break;
      }
    }
    if (!customerSnap) {
      // Ҳамёндан пул олинган, лекин қайтариладиган ҳисоб топилмади —
      // пулни жимгина йўқотмаймиз: бекор қилиш рад этилади, админ кўради.
      console.error(JSON.stringify({
        action: 'orderCancelRefund', result: 'refused', errorCode: 'REFUND_ACCOUNT_NOT_FOUND',
        orderId: orderRef.id, walletRefund,
      }));
      throw new functions.https.HttpsError(
          'failed-precondition', 'REFUND_ACCOUNT_NOT_FOUND', { orderId: orderRef.id });
    }
    bonusCtx = await settlementLedger.prepareBonusInTx(
        t, db, customerRef.id, { idempotencyKey: orderCancelRefundKey(orderRef.id) });
  }
  return { orderRef, od, inv, invSnaps, walletRefund, customerRef, customerSnap, bonusCtx, incentiveCtx };
}

/** @returns {number} ҳақиқатда қайтарилган ҳамён суммаси */
function commitOrderCancelInTx(t, ctx, { orderPatch, actorUid, actorRole, createdBy, reason }) {
  for (let i = 0; i < ctx.inv.length; i += 1) {
    const s = ctx.invSnaps[i];
    if (!s.exists) continue;
    const totalStock = Number((s.data() || {}).totalStock) || 0;
    if (totalStock <= 0) continue;
    t.update(ctx.inv[i].ref, {
      soldToday: admin.firestore.FieldValue.increment(-ctx.inv[i].qty),
    });
  }

  let refunded = 0;
  if (ctx.bonusCtx && !ctx.bonusCtx.jExists) {
    const od = ctx.od;
    const orderId = ctx.orderRef.id;
    const bal = parseInt(String(ctx.customerSnap.data()?.bonusBalance ?? 0), 10) || 0;
    t.set(ctx.customerRef, {
      bonusBalance: bal + ctx.walletRefund,
      balanceUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
    settlementLedger.commitBonusInTx(t, ctx.bonusCtx, {
      delta: ctx.walletRefund,
      kind: 'order_cancel_refund',
      refType: 'order',
      refId: orderId,
      meta: { walletRefund: ctx.walletRefund, status: String(orderPatch.status || '') },
      postedBy: actorUid,
      postedRole: actorRole,
    });
    const ledgerId = ctx.customerRef.collection('wallet_ledger').doc().id;
    t.set(ctx.customerRef.collection('wallet_ledger').doc(ledgerId), {
      type: 'order_cancel_refund',
      amount: ctx.walletRefund,
      module: ledgerModuleOfOrder(od.type),
      refType: 'order',
      refId: orderId,
      meta: { reason },
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      createdBy,
    });
    refunded = ctx.walletRefund;
  }

  incentivesCore.commitIncentiveRefundInTx(t, db, admin, ctx.incentiveCtx, { actor: actorUid, nowMs: Date.now() });

  t.update(ctx.orderRef, orderPatch);
  return refunded;
}

/**
 * Мижоз: нон/улгуржи буюртмани бекор (фақат эрта ҳолат).
 * Захира қайтариш + ҳамён refund (agar balanceApplied > 0).
 */
exports.customerCancelOrder = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Authentication required');
  }
  const orderId = String((data && data.orderId) || '').trim();
  const reason = String((data && data.reason) || 'Мижоз бекор қилди').trim().slice(0, 200);
  if (!orderId) {
    throw new functions.https.HttpsError('invalid-argument', 'orderId required');
  }

  const callerUid = canonicalUid(callerPhone(context));
  if (!callerUid || callerUid.length < 9) {
    throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
  }

  const orderRef = db.collection('orders').doc(orderId);
  const idemKey = `customer_cancel_${orderId}`;
  const idemRef = db.collection('wallet_idempotency').doc(idemKey);
  const existing = await idemRef.get();
  if (existing.exists) {
    return existing.data().result || { ok: true, duplicate: true };
  }
  // Restoran buyurtmasi — `customerCancelRestaurantOrder` (faqat `placed`,
  // 2 % hali yechilmagan); bu yerdagi hamyon qaytimi unga tegishli emas.
  {
    const guard = await orderRef.get();
    if (guard.exists && String((guard.data() || {}).type || '') === 'restaurant') {
      throw new functions.https.HttpsError('failed-precondition',
          'USE_RESTAURANT_CANCEL', { code: 'USE_RESTAURANT_CANCEL' });
    }
    // Бизнес буюртмаси — `customerCancelBusinessOrder` (фақат `placed`); бу ердаги ҳамён қайтими тегишли эмас.
    if (guard.exists && isBusinessOrder(guard.data())) {
      throw new functions.https.HttpsError('failed-precondition',
          'USE_BUSINESS_CANCEL', { code: 'USE_BUSINESS_CANCEL' });
    }
  }

  let txDuplicate = null;
  const result = await db.runTransaction(async (t) => {
    const idemSnap = await t.get(idemRef);
    if (idemSnap.exists) {
      txDuplicate = idemSnap.data().result;
      return null;
    }
    const snap = await t.get(orderRef);
    if (!snap.exists) {
      throw new functions.https.HttpsError('not-found', 'order not found');
    }
    const od = snap.data() || {};
    const owner = canonicalUid(String(od.userPhone || od.phone || ''));
    if (!owner || owner !== callerUid) {
      throw new functions.https.HttpsError('permission-denied', 'Not your order');
    }

    const status = String(od.status || '');
    const fs = String(od.fulfillmentStatus || '').toLowerCase();
    const cancelledAlready = status === 'cancelled' || status === 'rejected'
        || fs === 'cancelled';
    if (cancelledAlready) {
      const out = { ok: true, already: true, orderId };
      t.set(idemRef, {
        type: 'customerCancelOrder',
        result: out,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      return out;
    }

    // «AVA Супермаркет» (эга 2026-11-20): мижоз фақат `new` ҳолатида бекор қилади; қабул
    // қилингач (йиғиш/тортиш бошланган) — фақат админ (`adminSetOrderStatus` → rejected).
    if (String(od.subtype || '') === 'supermarket' && status !== 'new') {
      console.warn(JSON.stringify({
        action: 'customerCancelOrder', result: 'refused', errorCode: 'SUPERMARKET_CANCEL_ONLY_NEW',
        orderId, status,
      }));
      throw new functions.https.HttpsError('failed-precondition',
          'Буюртма қабул қилинган — бекор қилиш учун қўллаб-қувватлашга ёзинг.', {
            code: 'SUPERMARKET_CANCEL_ONLY_NEW',
            messages: {
              uz_Cyrl: 'Буюртма қабул қилинган — бекор қилиш учун қўллаб-қувватлашга ёзинг.',
              uz_Latn: 'Buyurtma qabul qilingan — bekor qiliş uçun qöllab-quvvatlaşga yozing.',
              ru: 'Заказ уже принят — для отмены напишите в поддержку.',
            },
          });
    }

    // Курьер олиб кетгандан кейин / тўлангандан кейин (қисман ҳамён + нақд) — йўқ.
    const blockedFs = ['courier_picked', 'arrived', 'completed', 'in_delivery'];
    if (blockedFs.includes(fs) || status === 'in_delivery' || status === 'delivered') {
      throw new functions.https.HttpsError(
          'failed-precondition',
          'Бу ҳолатда бекор қилиб бўлмайди',
      );
    }
    const allowedStatus = ['new', 'accepted', 'ready', ''].includes(status);
    const allowedFs = ['', 'pending', 'confirmed', 'ready'].includes(fs);
    if (!allowedStatus || !allowedFs) {
      throw new functions.https.HttpsError(
          'failed-precondition',
          'Бу ҳолатда бекор қилиб бўлмайди',
      );
    }

    // Захира + ҳамён қайтариш (ўқиш фазаси → ёзиш фазаси).
    const cancelCtx = await prepareOrderCancelInTx(t, orderRef, od);
    const walletRefund = commitOrderCancelInTx(t, cancelCtx, {
      orderPatch: {
        status: 'cancelled',
        fulfillmentStatus: 'cancelled',
        cancelReason: reason || 'Мижоз бекор қилди',
        cancelledAt: admin.firestore.FieldValue.serverTimestamp(),
        cancelledBy: callerUid,
        statusUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      },
      actorUid: callerUid,
      actorRole: 'client',
      createdBy: 'customerCancelOrder',
      reason,
    });

    const out = { ok: true, orderId, walletRefund };
    t.set(idemRef, {
      type: 'customerCancelOrder',
      result: out,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    return out;
  });

  if (txDuplicate) return txDuplicate;
  return result;
});

/**
 * Sotuvchi mini-kassa — joyida sotuv (tayyor taom/non).
 * Naqd / hamyon / aralash; zaxira −; buyurtma darhol paid+completed.
 */
exports.sellerPlaceSale = functions.https.onCall(async (data, context) => {
  const sellerUid = await requireCallerRoles(
      context,
      ['seller', 'admin', 'superadmin'],
      'Faqat sotuvchi',
  );

  const idempotencyKey = String((data && data.idempotencyKey) || '').trim();
  if (!idempotencyKey) {
    throw new functions.https.HttpsError('invalid-argument', 'idempotencyKey kerak');
  }

  const itemsIn = Array.isArray(data && data.items) ? data.items : [];
  if (itemsIn.length < 1 || itemsIn.length > 40) {
    throw new functions.https.HttpsError('invalid-argument', 'items kerak');
  }

  const cashPaid = Math.trunc(Number((data && data.cashPaid) || 0));
  const walletPaid = Math.trunc(Number((data && data.walletPaid) || 0));
  if (!Number.isInteger(cashPaid) || cashPaid < 0) {
    throw new functions.https.HttpsError('invalid-argument', 'cashPaid >= 0');
  }
  if (!Number.isInteger(walletPaid) || walletPaid < 0) {
    throw new functions.https.HttpsError('invalid-argument', 'walletPaid >= 0');
  }

  const customerPhoneRaw = String((data && data.customerPhone) || '').trim();
  const customerUid = customerPhoneRaw ? canonicalUid(customerPhoneRaw) : '';
  if (walletPaid > 0 && (!customerUid || customerUid.length < 12)) {
    throw new functions.https.HttpsError(
        'invalid-argument',
        'Hamyon uchun mijoz telefoni kerak',
    );
  }

  const idemRef = db.collection('wallet_idempotency').doc(idempotencyKey);
  const existing = await idemRef.get();
  if (existing.exists) {
    return existing.data().result || { ok: true, duplicate: true };
  }

  const items = [];
  const agg = {};
  let computedTotal = 0;
  for (let i = 0; i < itemsIn.length; i += 1) {
    const row = itemsIn[i] || {};
    const kind = String(row.kind || '').toLowerCase();
    // «Овқат» модули олиб ташланди (2026-10-11) — эски POS ҳам сотолмасин.
    if (kind === 'food') {
      throw new functions.https.HttpsError(
          'failed-precondition',
          'Овқат бўлими ёпилди — фақат нон сотилади.',
          { code: 'FOOD_MODULE_REMOVED' });
    }
    if (kind !== 'bread') {
      throw new functions.https.HttpsError('invalid-argument', 'bad item kind');
    }
    const inventoryId = String(row.inventoryId || '').trim();
    const qty = Number(row.qty || 0);
    if (!inventoryId || !Number.isFinite(qty) || qty <= 0) {
      throw new functions.https.HttpsError('invalid-argument', 'bad item');
    }
    const catalog = await resolveSellerCatalogLine(kind, inventoryId);
    const unitPrice = catalog.unitPrice;
    const name = catalog.name;
    const lineTotal = Math.round(unitPrice * qty);
    computedTotal += lineTotal;
    items.push({
      kind,
      inventoryId,
      name,
      emoji: catalog.emoji || String(row.emoji || ''),
      price: unitPrice,
      qty,
      unit: catalog.unit || String(row.unit || 'dona'),
      total: lineTotal,
    });
    const col = inventoryCollectionForDecrementKind(kind);
    const key = `${col}__${inventoryId}`;
    if (!agg[key]) {
      agg[key] = { col, id: inventoryId, qty: 0, label: name };
    }
    agg[key].qty += qty;
  }

  if (computedTotal <= 0) {
    throw new functions.https.HttpsError('invalid-argument', 'jami 0');
  }
  if (cashPaid + walletPaid < computedTotal) {
    throw new functions.https.HttpsError(
        'invalid-argument',
        `Kam to'lov: ${cashPaid + walletPaid} < ${computedTotal}`,
    );
  }
  if (walletPaid > computedTotal) {
    throw new functions.https.HttpsError(
        'invalid-argument',
        'walletPaid > jami',
    );
  }

  const orderType = 'bread';
  const orderRef = db.collection('orders').doc();
  const changeCredit = Math.max(0, cashPaid + walletPaid - computedTotal);

  let txDuplicate = null;
  const result = await db.runTransaction(async (t) => {
    const idemSnap = await t.get(idemRef);
    if (idemSnap.exists) {
      txDuplicate = idemSnap.data().result;
      return null;
    }

    const invKeys = Object.keys(agg);
    const invSnaps = {};
    for (let i = 0; i < invKeys.length; i += 1) {
      const row = agg[invKeys[i]];
      invSnaps[invKeys[i]] = await t.get(db.collection(row.col).doc(row.id));
    }

    let customerRef = null;
    let customerSnap = null;
    if (walletPaid > 0 || changeCredit > 0) {
      if (!customerUid || customerUid.length < 12) {
        throw new functions.https.HttpsError(
            'invalid-argument',
            'Qaytim/hamyon uchun mijoz telefoni kerak',
        );
      }
      customerRef = db.collection('users').doc(customerUid);
      customerSnap = await t.get(customerRef);
      if (!customerSnap.exists) {
        const uid9 = userUid(customerPhoneRaw);
        if (uid9 !== customerUid) {
          customerRef = db.collection('users').doc(uid9);
          customerSnap = await t.get(customerRef);
        }
      }
      if (!customerSnap.exists) {
        throw new functions.https.HttpsError(
            'not-found',
            'Mijoz topilmadi — ilovada ro\'yxatdan o\'tsin',
        );
      }
    }

    const failures = [];
    for (let i = 0; i < invKeys.length; i += 1) {
      const row = agg[invKeys[i]];
      const snap = invSnaps[invKeys[i]];
      const need = row.qty;
      if (!snap.exists) continue;
      const d = snap.data() || {};
      const total = Number(d.totalStock) || 0;
      const sold = Number(d.soldToday) || 0;
      if (total <= 0) continue;
      const remaining = total - sold;
      if (remaining + 1e-9 < need) {
        failures.push(`${row.label}: kerak ${need}, qoldi ${remaining}`);
      }
    }
    if (failures.length > 0) {
      throw new functions.https.HttpsError(
          'failed-precondition',
          failures.join('; '),
      );
    }

    for (let i = 0; i < invKeys.length; i += 1) {
      const row = agg[invKeys[i]];
      const snap = invSnaps[invKeys[i]];
      const ref = db.collection(row.col).doc(row.id);
      const need = row.qty;
      if (!snap.exists) {
        t.set(ref, { totalStock: 0, soldToday: need });
        continue;
      }
      t.update(ref, { soldToday: admin.firestore.FieldValue.increment(need) });
    }

    if ((walletPaid > 0 || changeCredit > 0) && customerRef && customerSnap) {
      const balance = Math.trunc(
          Number((customerSnap.data() || {}).bonusBalance || 0));
      if (walletPaid > 0 && balance < walletPaid) {
        throw new functions.https.HttpsError(
            'failed-precondition',
            `Hamyon yetarli emas: ${balance} < ${walletPaid}`,
        );
      }
      const bonusDelta = changeCredit - walletPaid;
      if (bonusDelta !== 0) {
        const bonusCtx = await settlementLedger.prepareBonusInTx(
            t, db, customerRef.id,
            { idempotencyKey: `seller_sale_${idempotencyKey}` });
        t.set(customerRef, {
          bonusBalance: balance + bonusDelta,
          balanceUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
        }, { merge: true });
        if (walletPaid > 0) {
          const debitId = customerRef.collection('wallet_ledger').doc().id;
          t.set(customerRef.collection('wallet_ledger').doc(debitId), {
            type: 'purchase_debit',
            amount: -walletPaid,
            module: 'seller_pos',
            refType: 'order',
            refId: orderRef.id,
            meta: { orderTotal: computedTotal },
            createdAt: admin.firestore.FieldValue.serverTimestamp(),
            createdBy: 'sellerPlaceSale',
          });
        }
        if (changeCredit > 0) {
          const creditId = customerRef.collection('wallet_ledger').doc().id;
          t.set(customerRef.collection('wallet_ledger').doc(creditId), {
            type: 'change_accrued',
            amount: changeCredit,
            module: 'seller_pos',
            refType: 'order',
            refId: orderRef.id,
            meta: { orderTotal: computedTotal, cashPaid, walletPaid },
            createdAt: admin.firestore.FieldValue.serverTimestamp(),
            createdBy: 'sellerPlaceSale',
          });
        }
        settlementLedger.commitBonusInTx(t, bonusCtx, {
          delta: bonusDelta,
          kind: 'seller_pos_sale',
          refType: 'order',
          refId: orderRef.id,
          meta: { module: 'seller_pos', cashPaid, walletPaid, changeCredit },
          postedBy: sellerUid,
          postedRole: 'seller',
        });
      }
    }

    const walkIn = !customerUid;
    const orderUserPhone = walkIn ? sellerUid : (customerRef ? customerRef.id : customerUid);
    const paymentMethod = walletPaid > 0 && cashPaid > 0
        ? 'mixed'
        : (walletPaid > 0 ? 'wallet' : 'cash');

    t.set(orderRef, {
      type: orderType,
      userName: walkIn ? 'Walk-in' : '',
      userPhone: orderUserPhone,
      phone: orderUserPhone,
      address: '',
      items,
      total: computedTotal,
      balanceApplied: walletPaid,
      cashDue: Math.max(0, computedTotal - walletPaid),
      cashPaid,
      status: 'delivered',
      fulfillmentStatus: 'completed',
      paymentStatus: 'paid',
      fulfillmentMode: 'pos',
      paymentMethod,
      paidAmount: cashPaid + walletPaid,
      paidBySellerId: sellerUid,
      paidAt: admin.firestore.FieldValue.serverTimestamp(),
      completedAt: admin.firestore.FieldValue.serverTimestamp(),
      deliveredAt: admin.firestore.FieldValue.serverTimestamp(),
      walkIn,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      statusUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
      ...(changeCredit > 0 ? { changeCredited: changeCredit } : {}),
    });

    const out = {
      ok: true,
      orderId: orderRef.id,
      total: computedTotal,
      cashPaid,
      walletPaid,
      changeCredit,
    };
    t.set(idemRef, {
      type: 'sellerPlaceSale',
      result: out,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    return out;
  });

  if (txDuplicate) return txDuplicate;
  return result;
});

/**
 * Sotuvchi smena xulosasi — bugungi (Asia/Tashkent) to'lovlar.
 * `orders.paidBySellerId` + `paidAt` oralig'i.
 */
exports.sellerGetShiftSummary = functions.https.onCall(async (data, context) => {
  const sellerUid = await requireCallerRoles(
      context,
      ['seller', 'admin', 'superadmin'],
      'Faqat sotuvchi',
  );

  const dayKeyIn = String((data && data.dateKey) || '').trim();
  const fmt = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Tashkent',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  });
  const dayKey = /^\d{4}-\d{2}-\d{2}$/.test(dayKeyIn)
      ? dayKeyIn
      : fmt.format(new Date());
  const [y, m, d] = dayKey.split('-').map((x) => Number(x));
  // Tashkent = UTC+5 (DST yo'q)
  const startMs = Date.UTC(y, m - 1, d, 0, 0, 0, 0) - 5 * 3600 * 1000;
  const endMs = startMs + 24 * 3600 * 1000;
  const start = admin.firestore.Timestamp.fromMillis(startMs);
  const end = admin.firestore.Timestamp.fromMillis(endMs);

  const snap = await db.collection('orders')
      .where('paidBySellerId', '==', sellerUid)
      .where('paidAt', '>=', start)
      .where('paidAt', '<', end)
      .limit(300)
      .get();

  let total = 0;
  let cashPaid = 0;
  let walletPaid = 0;
  let changeCredit = 0;
  let posCount = 0;
  let pickupCount = 0;
  for (const doc of snap.docs) {
    const od = doc.data() || {};
    total += Math.trunc(Number(od.total || 0));
    cashPaid += Math.trunc(Number(od.cashPaid || 0));
    walletPaid += Math.trunc(Number(od.balanceApplied || od.walletPaid || 0));
    changeCredit += Math.trunc(Number(od.changeCredited || 0));
    const mode = String(od.fulfillmentMode || '');
    if (mode === 'pos') posCount += 1;
    else if (mode === 'pickup') pickupCount += 1;
  }

  return {
    ok: true,
    dateKey: dayKey,
    count: snap.size,
    total,
    cashPaid,
    walletPaid,
    changeCredit,
    posCount,
    pickupCount,
  };
});

exports.sellerGetCustomerWalletBalance = functions.https.onCall(async (data, context) => {
  await requireCallerRoles(
      context,
      ['seller', 'admin', 'superadmin'],
      'Faqat sotuvchi',
  );
  const customerPhone = String((data && data.customerPhone) || '').trim();
  if (!customerPhone) {
    throw new functions.https.HttpsError('invalid-argument', 'customerPhone kerak');
  }
  const uid9 = userUid(customerPhone);
  const uid12 = canonicalUid(customerPhone);
  let customerRef = db.collection('users').doc(uid12);
  let userSnap = await customerRef.get();
  if (!userSnap.exists && uid9 !== uid12) {
    customerRef = db.collection('users').doc(uid9);
    userSnap = await customerRef.get();
  }
  const bonusBalance = userSnap.exists
      ? parseInt(String(userSnap.data()?.bonusBalance ?? 0), 10) || 0
      : 0;
  return { bonusBalance, uid: customerRef.id, found: userSnap.exists };
});

/** Pickup buyurtmani «Tayyor» qilish. */
exports.sellerMarkPickupReady = functions.https.onCall(async (data, context) => {
  const sellerUid = await requireCallerRoles(
      context,
      ['seller', 'admin', 'superadmin'],
      'Faqat sotuvchi',
  );
  const orderId = String((data && data.orderId) || '').trim();
  if (!orderId) {
    throw new functions.https.HttpsError('invalid-argument', 'orderId kerak');
  }
  const ref = db.collection('orders').doc(orderId);
  const snap = await ref.get();
  if (!snap.exists) {
    throw new functions.https.HttpsError('not-found', 'Buyurtma topilmadi');
  }
  const od = snap.data() || {};
  if (String(od.fulfillmentMode || '') !== 'pickup') {
    throw new functions.https.HttpsError('failed-precondition', 'Faqat olib ketish');
  }
  if (od.paymentStatus === 'paid') {
    throw new functions.https.HttpsError('failed-precondition', 'Allaqachon to\'langan');
  }
  const fs = String(od.fulfillmentStatus || 'pending');
  if (fs === 'ready' || fs === 'completed') {
    return { ok: true, already: true };
  }
  if (fs !== 'pending' && fs !== 'confirmed') {
    throw new functions.https.HttpsError('failed-precondition', `Holat: ${fs}`);
  }
  await ref.update({
    fulfillmentStatus: 'ready',
    status: 'ready',
    sellerReadyBy: sellerUid,
    sellerReadyAt: admin.firestore.FieldValue.serverTimestamp(),
    statusUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  return { ok: true };
});

/**
 * Pickup buyurtma — mijoz kelganda joyida to'lov (naqd/hamyon/aralash).
 */
exports.sellerSubmitPickupPayment = functions.https.onCall(async (data, context) => {
  const sellerUid = await requireCallerRoles(
      context,
      ['seller', 'admin', 'superadmin'],
      'Faqat sotuvchi',
  );
  const orderId = String((data && data.orderId) || '').trim();
  const cashPaid = Math.trunc(Number((data && data.cashPaid) || 0));
  const walletPaid = Math.trunc(Number((data && data.walletPaid) || 0));
  if (!orderId) {
    throw new functions.https.HttpsError('invalid-argument', 'orderId kerak');
  }
  if (!Number.isInteger(cashPaid) || cashPaid < 0) {
    throw new functions.https.HttpsError('invalid-argument', 'cashPaid >= 0');
  }
  if (!Number.isInteger(walletPaid) || walletPaid < 0) {
    throw new functions.https.HttpsError('invalid-argument', 'walletPaid >= 0');
  }

  const idempotencyKey = `seller_pickup_pay_${orderId}`;
  const idemRef = db.collection('wallet_idempotency').doc(idempotencyKey);
  const existing = await idemRef.get();
  if (existing.exists) {
    return existing.data().result || { ok: true, duplicate: true };
  }

  const orderRef = db.collection('orders').doc(orderId);
  let txDuplicate = null;
  const result = await db.runTransaction(async (t) => {
    const idemSnap = await t.get(idemRef);
    if (idemSnap.exists) {
      txDuplicate = idemSnap.data().result;
      return null;
    }
    const orderSnap = await t.get(orderRef);
    if (!orderSnap.exists) {
      throw new functions.https.HttpsError('not-found', 'Buyurtma topilmadi');
    }
    const od = orderSnap.data() || {};
    if (String(od.fulfillmentMode || '') !== 'pickup') {
      throw new functions.https.HttpsError('failed-precondition', 'Faqat olib ketish');
    }
    if (od.paymentStatus === 'paid' && String(od.fulfillmentStatus) === 'completed') {
      const paidOut = {
        ok: true,
        idempotent: true,
        orderId,
        total: Math.trunc(Number(od.total || 0)),
        cashPaid: Math.trunc(Number(od.cashPaid || 0)),
        walletPaid: Math.trunc(Number(od.balanceApplied || 0)),
        changeCredit: Math.trunc(Number(od.changeCredited || 0)),
      };
      t.set(idemRef, {
        type: 'sellerSubmitPickupPayment',
        result: paidOut,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      return paidOut;
    }
    const fs = String(od.fulfillmentStatus || '');
    if (fs !== 'ready') {
      throw new functions.https.HttpsError(
          'failed-precondition',
          fs === 'pending' || fs === 'confirmed'
              ? 'Avval «Tayyor» qiling'
              : `Holat: ${fs}`,
      );
    }

    const orderTotal = Math.trunc(Number(od.total || od.grandTotal || 0));
    if (orderTotal <= 0) {
      throw new functions.https.HttpsError('invalid-argument', 'jami noto\'g\'ri');
    }
    const preApplied = Math.max(0, Math.trunc(Number(od.balanceApplied || 0)));
    const remainingDue = Math.max(0, orderTotal - preApplied);

    // Буюртмада ҳамён тўлиқ — қўшимча тўловсиз якун.
    if (remainingDue <= 0 || (od.paymentStatus === 'paid' && preApplied >= orderTotal)) {
      t.update(orderRef, {
        paymentStatus: 'paid',
        paymentMethod: od.paymentMethod || 'wallet',
        paidAmount: orderTotal,
        balanceApplied: Math.max(preApplied, orderTotal),
        cashDue: 0,
        fulfillmentStatus: 'completed',
        status: 'delivered',
        paidBySellerId: sellerUid,
        paidAt: od.paidAt || admin.firestore.FieldValue.serverTimestamp(),
        completedAt: admin.firestore.FieldValue.serverTimestamp(),
        deliveredAt: admin.firestore.FieldValue.serverTimestamp(),
        statusUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      const prepaidOut = {
        ok: true,
        orderId,
        total: orderTotal,
        cashPaid: 0,
        walletPaid: Math.max(preApplied, orderTotal),
        changeCredit: 0,
        prepaid: true,
      };
      t.set(idemRef, {
        type: 'sellerSubmitPickupPayment',
        result: prepaidOut,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      return prepaidOut;
    }

    if (cashPaid + walletPaid < remainingDue) {
      throw new functions.https.HttpsError(
          'invalid-argument',
          `Kam to'lov: ${cashPaid + walletPaid} < ${remainingDue}`,
      );
    }
    if (walletPaid > remainingDue) {
      throw new functions.https.HttpsError('invalid-argument', 'walletPaid > qoldiq');
    }
    const changeCredit = Math.max(0, cashPaid + walletPaid - remainingDue);

    const customerPhone = String(od.userPhone || od.phone || '');
    let customerRef = null;
    let customerSnap = null;
    if (walletPaid > 0 || changeCredit > 0) {
      const uid12 = canonicalUid(customerPhone);
      const uid9 = userUid(customerPhone);
      if (!uid12 || uid12.length < 12) {
        throw new functions.https.HttpsError(
            'failed-precondition',
            'Mijoz telefoni yo\'q',
        );
      }
      customerRef = db.collection('users').doc(uid12);
      customerSnap = await t.get(customerRef);
      if (!customerSnap.exists && uid9 !== uid12) {
        customerRef = db.collection('users').doc(uid9);
        customerSnap = await t.get(customerRef);
      }
      if (!customerSnap.exists) {
        throw new functions.https.HttpsError('not-found', 'Mijoz topilmadi');
      }
    }

    if ((walletPaid > 0 || changeCredit > 0) && customerRef && customerSnap) {
      const balance = Math.trunc(
          Number((customerSnap.data() || {}).bonusBalance || 0));
      if (walletPaid > 0 && balance < walletPaid) {
        throw new functions.https.HttpsError(
            'failed-precondition',
            `Hamyon yetarli emas: ${balance} < ${walletPaid}`,
        );
      }
      const bonusDelta = changeCredit - walletPaid;
      if (bonusDelta !== 0) {
        const bonusCtx = await settlementLedger.prepareBonusInTx(
            t, db, customerRef.id,
            { idempotencyKey: `seller_pickup_${orderId}` });
        t.set(customerRef, {
          bonusBalance: balance + bonusDelta,
          balanceUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
        }, { merge: true });
        if (walletPaid > 0) {
          const debitId = customerRef.collection('wallet_ledger').doc().id;
          t.set(customerRef.collection('wallet_ledger').doc(debitId), {
            type: 'purchase_debit',
            amount: -walletPaid,
            module: 'seller_pickup',
            refType: 'order',
            refId: orderId,
            meta: { orderTotal },
            createdAt: admin.firestore.FieldValue.serverTimestamp(),
            createdBy: 'sellerSubmitPickupPayment',
          });
        }
        if (changeCredit > 0) {
          const creditId = customerRef.collection('wallet_ledger').doc().id;
          t.set(customerRef.collection('wallet_ledger').doc(creditId), {
            type: 'change_accrued',
            amount: changeCredit,
            module: 'seller_pickup',
            refType: 'order',
            refId: orderId,
            meta: { orderTotal, cashPaid, walletPaid },
            createdAt: admin.firestore.FieldValue.serverTimestamp(),
            createdBy: 'sellerSubmitPickupPayment',
          });
        }
        settlementLedger.commitBonusInTx(t, bonusCtx, {
          delta: bonusDelta,
          kind: 'seller_pickup_pay',
          refType: 'order',
          refId: orderId,
          meta: { cashPaid, walletPaid, changeCredit },
          postedBy: sellerUid,
          postedRole: 'seller',
        });
      }
    }

    const paymentMethod = walletPaid > 0 && cashPaid > 0
        ? 'mixed'
        : (walletPaid > 0 ? 'wallet' : 'cash');

    t.update(orderRef, {
      paymentStatus: 'paid',
      paymentMethod: preApplied > 0 && (walletPaid > 0 || cashPaid > 0)
          ? 'mixed'
          : paymentMethod,
      paidAmount: preApplied + cashPaid + walletPaid,
      cashPaid,
      balanceApplied: preApplied + walletPaid,
      cashDue: 0,
      fulfillmentStatus: 'completed',
      status: 'delivered',
      paidBySellerId: sellerUid,
      paidAt: admin.firestore.FieldValue.serverTimestamp(),
      completedAt: admin.firestore.FieldValue.serverTimestamp(),
      deliveredAt: admin.firestore.FieldValue.serverTimestamp(),
      statusUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
      ...(changeCredit > 0 ? { changeCredited: changeCredit } : {}),
    });

    const out = {
      ok: true,
      orderId,
      total: orderTotal,
      cashPaid,
      walletPaid: preApplied + walletPaid,
      changeCredit,
    };
    t.set(idemRef, {
      type: 'sellerSubmitPickupPayment',
      result: out,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    return out;
  });

  if (txDuplicate) return txDuplicate;
  return result;
});

exports.courierMarkPicked = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Login required');
  }
  const orderId = String(data.orderId || '');
  // C-8 (audit 2026-10-16): 9 va 12 xonali shakl bir xil kuryer — kanon ID bilan solishtiriladi.
  const courierId = canonicalUid(assertCourierPhone(data.courierPhone));
  if (canonicalUid(callerPhone(context)) !== courierId) {
    throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
  }
  // 1) huquq ('finish' — to'xtatilgan kuryer ham qo'lidagini tugatadi);
  // 2) buyurtma shu kuryerning FAOL marshrutida; 3) tranzaksiyada —
  // boshqa kuryerga biriktirilmagan va kuryer o'zi mijoz emas
  // (`courier_auth.js`). Avval bu yerda hech qanday tekshiruv yo'q edi.
  await resolveAuthorizedCourierUid(data.courierPhone, COURIER_AUTH_MODES.finish);
  const lat = data.lat != null ? Number(data.lat) : null;
  const lng = data.lng != null ? Number(data.lng) : null;
  const ref = orderRefOrThrow(orderId);
  await courierAuth.assertOrderOnActiveRoute(courierId, orderId);
  await db.runTransaction(async (t) => {
    const od = await getOrderInTxOrThrow(t, ref);
    courierAuth.assertOrderActionable(od, courierId, 'courierMarkPicked', orderId);
    // Restoran buyurtmasi — faqat `courierPickupRestaurantOrder` (restoran
    // kodi, vykup to'lovi, bitta holat jadvali); bu yo'l uni kodsiz
    // `in_delivery` qilib, `restaurantStatus` bilan ajratib qo'yardi.
    if (String(od.type || '') === 'restaurant') {
      throw new functions.https.HttpsError('failed-precondition',
          'USE_RESTAURANT_PICKUP', { code: 'USE_RESTAURANT_PICKUP' });
    }
    // Бизнес буюртмаси — фақат `courierPickupBusinessOrder` (сотувчи коди, вэкуп, ҳолат жадвали).
    if (isBusinessOrder(od)) {
      throw new functions.https.HttpsError('failed-precondition',
          'USE_BUSINESS_PICKUP', { code: 'USE_BUSINESS_PICKUP' });
    }
    const fs = od.fulfillmentStatus || legacyStatusFromFulfillment(od.status || 'new');
    if (fs === 'cancelled' || fs === 'completed') {
      throw new functions.https.HttpsError('failed-precondition', 'order closed');
    }
    // C-9 (audit 2026-10-16): takror / kechikkan «olindi» holatni ORQAGA
    // qaytarmaydi (arrived → courier_picked) va audit yozuvini ko'paytirmaydi.
    if (fs === 'courier_picked' || fs === 'arrived' || fs === 'payment_pending_confirm') {
      return;
    }
    t.update(ref, {
      fulfillmentStatus: 'courier_picked',
      status: 'in_delivery',
      courierId,
      pickedAt: admin.firestore.FieldValue.serverTimestamp(),
      statusUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
      inDeliveryAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    t.set(ref.collection('payment_events').doc(), {
      action: 'courier_picked',
      actorType: 'courier',
      actorId: courierId,
      lat: Number.isFinite(lat) ? lat : null,
      lng: Number.isFinite(lng) ? lng : null,
      at: admin.firestore.FieldValue.serverTimestamp(),
    });
  });
  return { ok: true };
});

exports.courierCreateRoute = functions.https.onCall(async (data, context) => {
  try {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Login required');
    }

    const courierPhone = String(data.courierPhone || '');
    const courierDigits = assertCourierPhone(courierPhone);
    const caller = callerPhone(context);
    if (canonicalUid(caller) !== canonicalUid(courierDigits)) {
      throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
    }

    const courierId = await resolveAuthorizedCourierUid(courierPhone);

    const orderedIn = Array.isArray(data.orderedOrderIds) ? data.orderedOrderIds : [];
    const orderedOrderIds = orderedIn
      .map((id) => String(id || '').trim())
      .filter((id) => id.length > 0);
    if (orderedOrderIds.length < 1) {
      throw new functions.https.HttpsError('invalid-argument', 'orderedOrderIds required');
    }

    const result = await db.runTransaction(async (t) => {
      // Бир курьерда — битта фаол маршрут. Мавжуд бўлса, унга қўшамиз
      // (иккита active маршрут → яширин/етим буюртмаларни олдини олиш).
      const activeQuery = db.collection('delivery_routes')
        .where('courierId', '==', courierId)
        .where('status', 'in', ['active', 'ready'])
        .limit(1);
      const activeSnap = await t.get(activeQuery);
      const existingRoute = activeSnap.empty ? null : activeSnap.docs[0];

      const validated = [];
      for (let i = 0; i < orderedOrderIds.length; i += 1) {
        const orderId = orderedOrderIds[i];
        const orderRef = db.collection('orders').doc(orderId);
        const snap = await t.get(orderRef);
        if (!snap.exists) continue;
        const od = snap.data() || {};
        if (String(od.status || '') !== 'ready') continue;
        // Ega qarori 2026-10-08: kuryer o'zi mijoz bo'lgan buyurtmani olmaydi.
        if (courierAuth.isOwnOrder(od, courierId)) continue;
        // Restoran buyurtmasi — faqat `courierClaimRestaurantOrder` (pickup
        // kodi, vykup limiti, 2 % hisobi o'sha yerda); bu yo'l uni darhol
        // `in_delivery` qilib qo'yardi.
        if (String(od.type || '') === 'restaurant') continue;
        // Бизнес буюртмаси — фақат `courierClaimBusinessOrder` (вэкуп лимити, сотувчи коди).
        if (isBusinessOrder(od)) continue;
        // Олиб кетиш / POS буюртмаси курьерга тегишли эмас (мижоз ўзи олади).
        if (isCourierExcludedFulfillment(od)) continue;
        validated.push(orderId);
      }

      if (validated.length < 1) {
        throw new functions.https.HttpsError('failed-precondition', 'no_ready_orders');
      }

      let routeId;
      if (existingRoute) {
        const existingOrders = Array.isArray(existingRoute.data().orders)
          ? existingRoute.data().orders.slice()
          : [];
        for (const id of validated) {
          if (!existingOrders.includes(id)) existingOrders.push(id);
        }
        t.update(existingRoute.ref, {
          orders: existingOrders,
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        });
        routeId = existingRoute.id;
      } else {
        const routeRef = db.collection('delivery_routes').doc();
        t.set(routeRef, {
          orders: validated,
          courierId,
          status: 'active',
          currentIndex: 0,
          routeSource: 'courier_self',
          createdAt: admin.firestore.FieldValue.serverTimestamp(),
          startedAt: admin.firestore.FieldValue.serverTimestamp(),
        });
        routeId = routeRef.id;
      }

      for (let j = 0; j < validated.length; j += 1) {
        const orderId = validated[j];
        t.update(db.collection('orders').doc(orderId), {
          status: 'in_delivery',
          fulfillmentStatus: 'courier_picked',
          courierId,
          deliveryRouteId: routeId,
          statusUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
          inDeliveryAt: admin.firestore.FieldValue.serverTimestamp(),
        });
      }

      return { routeId, count: validated.length };
    });

    return result;
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('courierCreateRoute:', e);
    const msg = e && e.message ? String(e.message) : 'courierCreateRoute failed';
    throw new functions.https.HttpsError('internal', msg);
  }
});

/** Битта жавобдаги `ready` буюртмалар чегараси (техник ҳимоя, бизнес қоида эмас). */
const COURIER_READY_ORDERS_LIMIT = 500;

/**
 * Курьер маршрут қуриш экрани (`courier_mfy_selection_screen.dart`) учун
 * `ready` буюртмалар — ФАҚАТ маршрутга керакли майдонлар.
 *
 * Нега callable: `orders` қоидаси курьерга рўйхат бермайди (`isStaff()`да
 * `courier` йўқ — D-SERVICE-4 / D-CLEAN-1), қоида эса майдонларни кеса
 * олмайди: рўйхат очилса, ҳар бир курьер ҲАММА `ready` буюртманинг
 * телефони, исми, манзили ва саватини оларди (40-қоида). Бу ерда олишдан
 * олдин фақат `id`, МФЙ ва координата (Google Directions тартиблаши учун)
 * қайтади; тўлиқ маълумот — буюртма курьер маршрутига тушгандан кейин
 * (`orders` get қоидаси, `isActiveRouteCourierOfOrder`).
 *
 * Ҳуқуқ ва танлов `courierCreateRoute` билан бир хил: 'new' режим
 * (ишлайдиган capability), `status == 'ready'`, курьернинг ўз буюртмаси
 * эмас — экранда кўринган буюртмани сервер рад этмасин.
 */
exports.courierListReadyOrders = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Login required');
  }
  const caller = callerPhone(context);
  if (!/^\d{9,}$/.test(caller)) {
    throw new functions.https.HttpsError('permission-denied', 'Phone required');
  }
  const courierId = await resolveAuthorizedCourierUid(caller);

  const snap = await db.collection('orders')
    .where('status', '==', 'ready')
    .limit(COURIER_READY_ORDERS_LIMIT)
    .get();
  const num = (v) => (typeof v === 'number' && Number.isFinite(v) ? v : null);
  // Geo 4-bosqich (D-GEO-3): kuryer GPS'i berilsa — radius ichidagilar
  // (qo'shni tuman buyurtmasi yashirilmaydi, masofa hal qiladi).
  // `listNearbyRestaurantOrders` bilan bir xil qoida: koordinatasiz buyurtma
  // qoladi (joyi noma'lum — MFY bo'yicha ko'rinadi). GPS'siz chaqiruv (eski
  // APK) — avvalgidek hammasi.
  const cLat = num(data && data.lat);
  const cLng = num(data && data.lng);
  const hasLoc = cLat != null && cLng != null
    && Math.abs(cLat) <= 90 && Math.abs(cLng) <= 180 && !(cLat === 0 && cLng === 0);
  const radiusKm = courierReadyRadiusKm(data && data.radiusKm);
  const orders = [];
  snap.forEach((doc) => {
    const od = doc.data() || {};
    if (courierAuth.isOwnOrder(od, courierId)) return;
    // Restoran buyurtmalari — `listNearbyRestaurantOrders` (o'z proeksiyasi).
    if (String(od.type || '') === 'restaurant') return;
    // Бизнес буюртмалари — `listNearbyBusinessOrders` (ўз проекцияси).
    if (isBusinessOrder(od)) return;
    // Олиб кетиш / POS — курьер рўйхатида кўринмайди (`courierCreateRoute` билан бир хил).
    if (isCourierExcludedFulfillment(od)) return;
    const oLat = num(od.lat);
    const oLng = num(od.lng);
    // Радиус — олиш нуқтасидан (бўлса), push билан бир хил қоида (orderCourierOrigin, эга 2026-12-03).
    const origin = orderCourierOrigin(od);
    const gLat = num(origin.lat);
    const gLng = num(origin.lng);
    if (hasLoc && gLat != null && gLng != null
      && localTaxiGeo.haversineMeters(cLat, cLng, gLat, gLng) > radiusKm * 1000) {
      return;
    }
    const created = od.createdAt && typeof od.createdAt.toMillis === 'function'
      ? od.createdAt.toMillis()
      : null;
    orders.push({
      id: doc.id,
      mfy: typeof od.mfy === 'string' ? od.mfy : null,
      lat: oLat,
      lng: oLng,
      createdAtMs: created,
    });
  });
  orders.sort((a, b) => (b.createdAtMs || 0) - (a.createdAtMs || 0));
  return {
    orders,
    truncated: snap.size >= COURIER_READY_ORDERS_LIMIT,
    radiusKm: hasLoc ? radiusKm : null,
  };
});

/** D-GEO-3: kuryer radiusi — standart 15 km (restoran `NEARBY_RADIUS_KM_DEFAULT`
 * bilan bir xil), 1..50 oralig'ida. */
const COURIER_READY_RADIUS_KM_DEFAULT = 15;
function courierReadyRadiusKm(v) {
  const n = Number(v);
  if (!Number.isFinite(n)) return COURIER_READY_RADIUS_KM_DEFAULT;
  return Math.min(50, Math.max(1, Math.round(n)));
}

/**
 * Хавфсизлик тўри: курьерда фаол маршрут йўқ, лекин ўзига бириктирилган
 * `in_delivery` + тўланмаган буюртма(лар) бўлса — улардан автоматик фаол
 * маршрут тиклайди. Шу туфайли «Курьерда қотиб қолган» буюртма қайта кўринади.
 */
exports.courierRecoverOrphanRoute = functions.https.onCall(async (data, context) => {
  try {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Login required');
    }
    const courierPhone = String(data.courierPhone || '');
    const courierDigits = assertCourierPhone(courierPhone);
    if (canonicalUid(callerPhone(context)) !== canonicalUid(courierDigits)) {
      throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
    }
    // 'finish': faqat O'ZIGA allaqachon biriktirilgan buyurtmalarni
    // tiklaydi — to'xtatilgan kuryer ham qo'lidagini yo'qotmasin.
    const courierId = await resolveAuthorizedCourierUid(courierPhone, COURIER_AUTH_MODES.finish);

    // Аллақачон фаол маршрут борми?
    const activeSnap = await db.collection('delivery_routes')
      .where('courierId', '==', courierId)
      .where('status', '==', 'active')
      .limit(1)
      .get();
    if (!activeSnap.empty) {
      return { revived: false, routeId: activeSnap.docs[0].id, reason: 'has_active' };
    }

    // Етим буюртмалар: in_delivery & тўланмаган & шу курьерники.
    // C-3/C-4 (audit 2026-10-16): ҲАММА in_delivery ўқилмайди — фақат шу
    // курьернинг ID шакллари (12 ва 9 хонали) бўйича; ресторан буюртмаси
    // (`type == 'restaurant'`) маршрутга тушмайди (унинг ўз йўли бор).
    const idForms = /^998\d{9}$/.test(courierId) ? [courierId, courierId.slice(3)] : [courierId];
    const isOrphan = (od) => String((od && od.status) || '') === 'in_delivery'
      && canonicalUid(String((od && od.courierId) || '')) === courierId
      && od.paymentStatus !== 'paid'
      && String(od.type || '') !== 'restaurant'
      && !isBusinessOrder(od)
      && !courierAuth.isOwnOrder(od, courierId);
    const odSnap = await db.collection('orders')
      .where('courierId', 'in', idForms)
      .where('status', '==', 'in_delivery')
      .get();
    const candidateIds = [];
    odSnap.forEach((doc) => {
      if (isOrphan(doc.data())) candidateIds.push(doc.id);
    });

    if (candidateIds.length === 0) {
      return { revived: false, count: 0 };
    }

    // Маршрут + буюртмалар БИТТА транзакцияда: параллел икки чақирув битта
    // фаол маршрут беради, буюртма бошқа курьерга ўтган бўлса қўшилмайди.
    const routeRef = db.collection('delivery_routes').doc();
    const outcome = await db.runTransaction(async (t) => {
      const activeNow = await Promise.all(idForms.map((id) => t.get(db.collection('delivery_routes')
        .where('courierId', '==', id)
        .where('status', '==', 'active')
        .limit(1))));
      const held = activeNow.find((s) => !s.empty);
      if (held) return { revived: false, routeId: held.docs[0].id, reason: 'has_active' };

      const snaps = await Promise.all(candidateIds.map((id) => t.get(db.collection('orders').doc(id))));
      const orphanIds = snaps.filter((s) => s.exists && isOrphan(s.data())).map((s) => s.id);
      if (orphanIds.length === 0) return { revived: false, count: 0 };

      t.set(routeRef, {
        orders: orphanIds,
        courierId,
        status: 'active',
        currentIndex: 0,
        routeSource: 'auto_recover',
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
        startedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      for (const id of orphanIds) {
        t.update(db.collection('orders').doc(id), {
          courierId,
          deliveryRouteId: routeRef.id,
          statusUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
        });
      }
      return { revived: true, routeId: routeRef.id, count: orphanIds.length };
    });
    return outcome;
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('courierRecoverOrphanRoute:', e.message || e);
    throw new functions.https.HttpsError('internal', e.message || 'recover failed');
  }
});

exports.courierMarkArrived = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Login required');
  }
  const orderId = String(data.orderId || '');
  const courierId = canonicalUid(assertCourierPhone(data.courierPhone)); // C-8
  if (canonicalUid(callerPhone(context)) !== courierId) {
    throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
  }
  await resolveAuthorizedCourierUid(data.courierPhone, COURIER_AUTH_MODES.finish);
  const lat = data.lat != null ? Number(data.lat) : null;
  const lng = data.lng != null ? Number(data.lng) : null;
  const ref = orderRefOrThrow(orderId);
  await courierAuth.assertOrderOnActiveRoute(courierId, orderId);
  const od = await db.runTransaction(async (t) => {
    const cur = await getOrderInTxOrThrow(t, ref);
    courierAuth.assertOrderActionable(cur, courierId, 'courierMarkArrived', orderId);
    // Restoran buyurtmasi — `courierArriveRestaurantOrder` (holat jadvali
    // va mijozga bildirishnoma o'sha yerda).
    if (String(cur.type || '') === 'restaurant') {
      throw new functions.https.HttpsError('failed-precondition',
          'USE_RESTAURANT_ARRIVE', { code: 'USE_RESTAURANT_ARRIVE' });
    }
    if (isBusinessOrder(cur)) {
      throw new functions.https.HttpsError('failed-precondition',
          'USE_BUSINESS_ARRIVE', { code: 'USE_BUSINESS_ARRIVE' });
    }
    const fs = cur.fulfillmentStatus || '';
    if (fs !== 'courier_picked' && cur.status !== 'in_delivery') {
      throw new functions.https.HttpsError('failed-precondition', 'pick first');
    }
    t.update(ref, {
      fulfillmentStatus: 'arrived',
      status: 'in_delivery',
      courierId,
      arrivedAt: admin.firestore.FieldValue.serverTimestamp(),
      statusUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    t.set(ref.collection('payment_events').doc(), {
      action: 'courier_arrived',
      actorType: 'courier',
      actorId: courierId,
      lat: Number.isFinite(lat) ? lat : null,
      lng: Number.isFinite(lng) ? lng : null,
      at: admin.firestore.FieldValue.serverTimestamp(),
    });
    return cur;
  });

  try {
    const customerPhone = od.userPhone || od.phone || '';
    await notifyCourierArrivedToCustomer(customerPhone, {
      orderId,
      module: 'orders',
    });
  } catch (e) {
    console.error('courierMarkArrived notify:', e.message || e);
  }

  return { ok: true };
});

/** Курьер: мижоз кошелёк қолдиғи (Firestore rules курьерга users o'qishni taqiqlaydi). */
exports.courierGetCustomerWalletBalance = functions.https.onCall(async (data, context) => {
  try {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Login required');
    }

    const courierPhone = String(data.courierPhone || '');
    const customerPhone = String(data.customerPhone || '');
    const courierDigits = assertCourierPhone(courierPhone);
    const caller = callerPhone(context);
    if (canonicalUid(caller) !== canonicalUid(courierDigits)) {
      throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
    }

    await resolveAuthorizedCourierUid(courierPhone, COURIER_AUTH_MODES.finish);

    if (!customerPhone.trim()) {
      throw new functions.https.HttpsError('invalid-argument', 'customerPhone required');
    }
    // Faqat o'z faol marshrutidagi mijoz — avval istalgan raqamning
    // hamyon qoldig'i qaytarilardi (40-qoida).
    await courierAuth.assertCustomerOnActiveRoute(courierPhone, customerPhone);

    const uid9 = userUid(customerPhone);
    const uid12 = canonicalUid(customerPhone);
    let customerRef = db.collection('users').doc(uid12);
    let userSnap = await customerRef.get();
    if (!userSnap.exists && uid9 !== uid12) {
      customerRef = db.collection('users').doc(uid9);
      userSnap = await customerRef.get();
    }

    const bonusBalance = userSnap.exists
      ? parseInt(String(userSnap.data()?.bonusBalance ?? 0), 10) || 0
      : 0;

    return { bonusBalance, uid: customerRef.id };
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('courierGetCustomerWalletBalance:', e.message || e);
    throw new functions.https.HttpsError(
      'internal',
      e.message || 'Failed to fetch wallet balance',
    );
  }
});

/**
 * `courierSubmitPayment` — TRANZAKSIYA qismi (21, 22-qoida).
 *
 * Avval buyurtma tranzaksiyadan TASHQARIDA o'qilib, yozuv batch bilan
 * qilinardi: ikki parallel chaqiruv (ikki marta bosish / retry) ikkalasi ham
 * `arrived`ni ko'rib, hamyondan ikki marta yechar yoki qaytimni ikki marta
 * yozar, `bonus:courier_submit_{orderId}` jurnali esa ustidan yozilib
 * balanslardan ajralardi. Endi buyurtma, mijoz qoldig'i va jurnal shu
 * tranzaksiyada o'qiladi; natija `wallet_idempotency`ga tushadi va takror
 * chaqiruv (shu kuryerdan) o'sha natijani oladi. (Parallel
 * `fix/courier-order-authz` ishidan ko'chirildi.)
 *
 * Huquq va marshrut tranzaksiyadan OLDIN tekshirilgan; bu yerda — o'qilgan
 * buyurtma bo'yicha yakuniy tekshiruv (`courierAuth.assertOrderActionable`).
 *
 * `done: true` — tayyor javob (takror yoki oldindan to'langan); aks holda
 * tranzaksiyadan keyingi qadamlar (courier_cash, kvitansiya) uchun qiymatlar.
 */
async function courierSubmitPaymentTx(t, {
  ref, orderId, courierId, linesIn, lat, lng,
}) {
  const idemRef = db.collection('wallet_idempotency').doc(`courier_submit_${orderId}`);
  const idemSnap = await t.get(idemRef);
  const od = await getOrderInTxOrThrow(t, ref);
  courierAuth.assertOrderActionable(od, courierId, 'courierSubmitPayment', orderId);
  if (idemSnap.exists) {
    return { done: true, result: { ...(idemSnap.data().result || { ok: true }), idempotent: true } };
  }
  const fs = od.fulfillmentStatus || '';
  if (fs !== 'arrived') {
    throw new functions.https.HttpsError('failed-precondition', 'arrived first');
  }
  if (od.paymentStatus === 'payment_pending_confirm') {
    throw new functions.https.HttpsError('failed-precondition', 'already_paid');
  }
  // AVA Супермаркет «олиб келганда тўлаш» (эга 2026-12-08, тузатиш): код СЎРАЛАДИ, лекин МАЖБУРИЙ ЭМАС («харидор уйда
  // бўлмаслиги мумкин») — «Пулни олдим» кодсиз ҳам ёпади; аудит учун код тасдиқланганми — қайд қилинади (deliveryCodeVerified).
  const podCode = od.payOnDelivery === true ? { deliveryCodeVerified: !!od.smDeliveryCodeVerifiedAt } : null;

  const orderTotal = parseInt(String(od.total ?? od.grandTotal ?? 0), 10);
  if (!Number.isFinite(orderTotal) || orderTotal <= 0) {
    throw new functions.https.HttpsError('invalid-argument', 'invalid order total');
  }
  const preApplied = Math.max(0, Math.trunc(Number(od.balanceApplied || 0)));
  const remainingDue = Math.max(0, orderTotal - preApplied);
  const alreadyPaidWallet = od.paymentStatus === 'paid' && remainingDue <= 0;

  // Буюртма вақтида ҳамён тўлиқ ёпилган — фақат етказишни якунлаш.
  if (alreadyPaidWallet || remainingDue <= 0) {
    if (od.paymentStatus === 'paid' && String(od.fulfillmentStatus) === 'completed') {
      throw new functions.https.HttpsError('failed-precondition', 'already_paid');
    }
    t.update(ref, {
      paymentStatus: 'paid',
      paymentMethod: od.paymentMethod || 'wallet',
      paidAmount: orderTotal,
      cashPaid: Math.trunc(Number(od.cashPaid || 0)),
      balanceApplied: Math.max(preApplied, orderTotal),
      cashDue: 0,
      fulfillmentStatus: 'completed',
      status: 'delivered',
      completedAt: admin.firestore.FieldValue.serverTimestamp(),
      deliveredAt: admin.firestore.FieldValue.serverTimestamp(),
      courierId: od.courierId || courierId,
      statusUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
      paidByCourierId: courierId,
      paidAt: od.paidAt || admin.firestore.FieldValue.serverTimestamp(),
    });
    const prepaidOut = {
      ok: true,
      orderId,
      orderTotal,
      prepaid: true,
      balanceApplied: Math.max(preApplied, orderTotal),
      changeCredit: 0,
    };
    t.set(idemRef, {
      type: 'courierSubmitPayment',
      result: prepaidOut,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    return { done: true, result: prepaidOut };
  }

  if (od.paymentStatus === 'paid') {
    throw new functions.https.HttpsError('failed-precondition', 'already_paid');
  }

  if (linesIn.length < 1 || linesIn.length > 20) {
    throw new functions.https.HttpsError('invalid-argument', 'lines required');
  }
  // AVA Супермаркет «олиб келганда тўлаш» (эга 2026-12-08): фақат нақд/карта — ҳамён ва маҳсулот қатори аралашмайди.
  if (od.payOnDelivery === true
      && linesIn.some((r) => !['cash', 'card'].includes(String((r || {}).kind || '').toLowerCase()))) {
    throw new functions.https.HttpsError('failed-precondition', 'ON_DELIVERY_CASH_CARD_ONLY',
        { reason: 'ON_DELIVERY_CASH_CARD_ONLY', code: 'ON_DELIVERY_CASH_CARD_ONLY' });
  }

  // K-5: «mahsulot» qatori — mahsulot KATALOGDA (faol) bo'lishi va narx
  // katalog narxidan YUQORI bo'lmasligi shart: oshirilgan narx qaytim
  // sifatida mijoz hamyoniga pul yaratardi. Pastroq narx (kelishuv) mumkin —
  // u qiymatni kamaytiradi. Nom, birlik, tavsiya narxi — katalogdan.
  // O'qish — tranzaksiyada, yozuvlardan oldin.
  const productCodes = linesIn
    .filter((r) => String((r || {}).kind || '').toLowerCase() === 'product')
    .map((r) => String(r.productCode || '').trim());
  if (productCodes.some((c) => !c)) {
    throw new functions.https.HttpsError('invalid-argument', 'product productCode required');
  }
  const catalog = productCodes.length > 0
    ? await procurementCatalog.load(productCodes, (r) => t.get(r))
    : new Map();

  const normalized = [];
  for (let i = 0; i < linesIn.length; i += 1) {
    const row = linesIn[i] || {};
    const kind = String(row.kind || '').toLowerCase();
    if (!['cash', 'card', 'product', 'wallet'].includes(kind)) {
      throw new functions.https.HttpsError('invalid-argument', 'bad line kind');
    }
    const unitPrice = parseInt(String(row.unitPrice ?? 0), 10);
    const qty = Number(row.qty ?? 1);
    const amount = parseInt(String(row.amount ?? 0), 10);
    if (!Number.isFinite(amount) || amount <= 0) {
      throw new functions.https.HttpsError('invalid-argument', 'bad amount');
    }
    let cat = null;
    if (kind === 'product') {
      if (!Number.isFinite(qty) || qty <= 0) {
        throw new functions.https.HttpsError('invalid-argument', 'bad product qty');
      }
      if (!Number.isFinite(unitPrice) || unitPrice <= 0) {
        throw new functions.https.HttpsError('invalid-argument', 'bad product unitPrice');
      }
      cat = catalog.get(String(row.productCode).trim());
      if (unitPrice > cat.price) {
        console.warn(JSON.stringify({
          action: 'courierSubmitPayment', orderId, result: 'denied', errorCode: 'PRICE_ABOVE_CATALOG',
          code: cat.code, unitPrice, catalogPrice: cat.price,
        }));
        throw new functions.https.HttpsError('failed-precondition',
          `Narx katalogdan yuqori: ${cat.code} ${unitPrice} > ${cat.price}`,
          { reason: 'PRICE_ABOVE_CATALOG', code: cat.code, catalogPrice: cat.price });
      }
      const expectedAmount = Math.round(qty * unitPrice);
      if (Math.abs(amount - expectedAmount) > 1) {
        throw new functions.https.HttpsError(
          'invalid-argument',
          `product amount ${amount} != qty*unitPrice ${expectedAmount}`,
        );
      }
    }
    normalized.push({
      kind,
      productCode: cat ? cat.code : String(row.productCode || ''),
      productLabel: cat ? cat.label : String(row.productLabel || ''),
      qty: Number.isFinite(qty) ? qty : 1,
      unit: cat ? cat.unit : String(row.unit || ''),
      unitPrice: Number.isFinite(unitPrice) ? unitPrice : 0,
      suggestedUnitPrice: cat ? cat.price : (parseInt(String(row.suggestedUnitPrice ?? unitPrice), 10) || 0),
      amount,
      createdByCourierId: courierId,
      createdAt: admin.firestore.Timestamp.now(),
    });
  }

  const totalSubmitted = paymentLinesTotal(normalized);
  if (totalSubmitted < remainingDue - 1) {
    throw new functions.https.HttpsError(
      'invalid-argument',
      `Underpaid: ${totalSubmitted} < ${remainingDue}`,
    );
  }
  // P-1 (ega, 2026-10-31: «курьер ортиқча нақдни мижоз ҳамёнига қайтим қилиб ўтказа олмайди»).
  // Нақд/карта қолган қарздан (маҳсулот ва ҳамён қаторларидан кейин) ошмайди — ортиқча нақд
  // қайтими мижозга НАҚД берилади, ҳамёнга эмас. Аввал ортиқча `changeCredit` бўлиб мижоз
  // ҳамёнига тушарди: курьер+мижоз келишса ҳамёнда пул пайдо бўларди (аудит P-1).
  // Маҳсулот (in-kind) ортиқчаси қайтим бўлиб ҳамёнга тушиши ЎЗГАРМАДИ — бу AVA маҳсулотни
  // сотиб олиши (нархи каталогдан юқори эмас, K-5).
  const cashCardSum = normalized
    .filter((l) => l.kind === 'cash' || l.kind === 'card')
    .reduce((s, l) => s + (parseInt(String(l.amount || 0), 10) || 0), 0);
  const cashCardCap = Math.max(0, remainingDue - (totalSubmitted - cashCardSum));
  if (cashCardSum > cashCardCap + 1) {
    console.warn(JSON.stringify({
      action: 'courierSubmitPayment', orderId, result: 'denied', errorCode: 'CASH_OVERPAY',
      cashCardSum, cashCardCap, remainingDue,
    }));
    throw new functions.https.HttpsError('failed-precondition', 'CASH_OVERPAY',
      { reason: 'CASH_OVERPAY', code: 'COURIER_CASH_OVERPAY', maxCash: cashCardCap });
  }
  const paidSum = totalSubmitted;
  const changeCredit = Math.max(0, totalSubmitted - remainingDue);

  const userPhone = String(od.userPhone || od.phone || '');
  const uid9 = userUid(userPhone);
  const uid12 = canonicalUid(userPhone);
  let customerRef = db.collection('users').doc(uid12);
  let userSnap = await t.get(customerRef);
  if (!userSnap.exists && uid9 !== uid12) {
    customerRef = db.collection('users').doc(uid9);
    userSnap = await t.get(customerRef);
  }
  if (!userSnap.exists) {
    throw new functions.https.HttpsError('not-found', 'customer user not found');
  }

  const walletSum = normalized
    .filter((l) => l.kind === 'wallet')
    .reduce((s, l) => s + (parseInt(String(l.amount || 0), 10) || 0), 0);

  const prevBalance = parseInt(String(userSnap.data()?.bonusBalance ?? 0), 10) || 0;
  if (walletSum > 0) {
    if (prevBalance < walletSum) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        `insufficient_balance: balance ${prevBalance}, required ${walletSum}`,
      );
    }
    const nonWalletSum = totalSubmitted - walletSum;
    const walletCap = remainingDue - nonWalletSum;
    if (walletSum > walletCap + 1) {
      throw new functions.https.HttpsError(
        'invalid-argument',
        `wallet_overpay: wallet ${walletSum} > remaining due ${walletCap}`,
      );
    }
  }

  // Ledger ko'zgusi — net = changeCredit - walletSum. READ fazasi (har qanday
  // yozuvdan oldin). Jurnal allaqachon bor — pul shu buyurtma uchun
  // harakatlangan: hech narsa yozmaymiz (journal va balans ajralmasin).
  const bonusDelta = changeCredit - walletSum;
  const bonusCtx = bonusDelta !== 0
    ? await settlementLedger.prepareBonusInTx(t, db, customerRef.id, {
      idempotencyKey: `courier_submit_${orderId}`,
    })
    : null;
  if (bonusCtx && bonusCtx.jExists) {
    console.error(JSON.stringify({
      action: 'courierSubmitPayment', orderId, result: 'denied', errorCode: 'JOURNAL_EXISTS',
    }));
    throw new functions.https.HttpsError('failed-precondition', 'already_paid');
  }

  // Barcha o'qishlar tugadi — endi yozuvlar.
  const module = ledgerModuleOfOrder(od.type);
  for (let i = 0; i < normalized.length; i += 1) {
    const lineRef = ref.collection('payment_lines').doc();
    t.set(lineRef, normalized[i]);
  }
  const orderPatch = {
    paymentStatus: 'paid',
    paymentMethod: resolvePaymentMethod(normalized),
    paidAmount: paidSum,
    paidByCourierId: courierId,
    paidAt: admin.firestore.FieldValue.serverTimestamp(),
    paidLat: Number.isFinite(lat) ? lat : null,
    paidLng: Number.isFinite(lng) ? lng : null,
    customerConfirmed: true,
    customerConfirmedAt: admin.firestore.FieldValue.serverTimestamp(),
    cashPaid: paidSum,
    fulfillmentStatus: 'completed',
    status: 'delivered',
    completedAt: admin.firestore.FieldValue.serverTimestamp(),
    deliveredAt: admin.firestore.FieldValue.serverTimestamp(),
    courierId: od.courierId || courierId,
    statusUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
  };
  if (changeCredit > 0) {
    orderPatch.changeCredited = changeCredit;
  }
  orderPatch.balanceApplied = preApplied + walletSum;
  orderPatch.cashDue = 0;
  if (podCode) Object.assign(orderPatch, podCode);
  t.update(ref, orderPatch);
  t.set(ref.collection('payment_events').doc(), {
    action: 'courier_submit_payment',
    actorType: 'courier',
    actorId: courierId,
    payload: { lines: normalized, paidSum, changeCredit, preApplied, remainingDue, ...(podCode || {}) },
    lat: Number.isFinite(lat) ? lat : null,
    lng: Number.isFinite(lng) ? lng : null,
    at: admin.firestore.FieldValue.serverTimestamp(),
  });
  t.set(ref.collection('payment_events').doc(), {
    action: 'courier_completed',
    actorType: 'courier',
    actorId: courierId,
    lat: Number.isFinite(lat) ? lat : null,
    lng: Number.isFinite(lng) ? lng : null,
    at: admin.firestore.FieldValue.serverTimestamp(),
  });
  for (let i = 0; i < normalized.length; i += 1) {
    const line = normalized[i];
    const kind = String(line.kind || '');
    const amount = parseInt(String(line.amount || 0), 10);
    if (!Number.isFinite(amount) || amount <= 0) continue;
    const ledgerRef = customerRef.collection('wallet_ledger').doc();
    if (kind === 'product') {
      t.set(ledgerRef, {
        type: 'order_payment_product',
        amount,
        module,
        refType: 'order',
        refId: orderId,
        meta: {
          productCode: line.productCode || '',
          productLabel: line.productLabel || '',
          qty: line.qty,
          unit: line.unit,
          unitPrice: line.unitPrice,
          debitCredit: 'none',
          note: 'in_kind_payment',
          pending: false,
        },
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
        createdBy: 'courier_submit',
      });
    } else if (kind !== 'wallet') {
      t.set(ledgerRef, {
        type: kind === 'card' ? 'order_payment_card' : 'order_payment_cash',
        amount: 0,
        module,
        refType: 'order',
        refId: orderId,
        meta: {
          paidAmount: amount,
          debitCredit: 'debit',
          note: `${kind} тўлов тасдиқланди`,
        },
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
        createdBy: 'courier_submit',
      });
    }
  }
  if (walletSum > 0) {
    t.update(customerRef, {
      bonusBalance: admin.firestore.FieldValue.increment(-walletSum),
      balanceUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    const walletDebitRef = customerRef.collection('wallet_ledger').doc();
    t.set(walletDebitRef, {
      type: 'purchase_debit',
      amount: -walletSum,
      module,
      refType: 'order',
      refId: orderId,
      meta: { orderTotal },
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      createdBy: 'courier_submit',
    });
  }
  if (changeCredit > 0) {
    t.update(customerRef, {
      bonusBalance: admin.firestore.FieldValue.increment(changeCredit),
      balanceUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    const ledgerRef = customerRef.collection('wallet_ledger').doc();
    t.set(ledgerRef, {
      type: 'change_accrued',
      amount: changeCredit,
      module,
      refType: 'order',
      refId: orderId,
      meta: { orderTotal, paidSum: totalSubmitted },
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      createdBy: 'courier_submit',
    });
  }

  if (bonusCtx) {
    settlementLedger.commitBonusInTx(t, bonusCtx, {
      delta: bonusDelta,
      kind: 'order_courier_submit',
      refType: 'order',
      refId: orderId,
      meta: { module, orderTotal, walletSum, changeCredit },
      postedBy: 'courier_submit',
      postedRole: 'courier',
    });
  }

  // R1 (C-1): kuryer qo'lidagi naqd/karta niyati to'lov bilan BIR tranzaksiyada
  // saqlanadi — ledger posti (tranzaksiyadan tashqarida) yiqilsa ham yozuv
  // yo'qolmaydi; `postCourierFieldCash` / `courierCashPendingSweep` tiklaydi.
  const fieldCashSums = normalized.reduce((acc, l) => {
    const a = parseInt(String(l.amount || 0), 10) || 0;
    if (l.kind === 'cash') acc.cashSum += a;
    else if (l.kind === 'card') acc.cardSum += a;
    return acc;
  }, { cashSum: 0, cardSum: 0 });
  if (fieldCashSums.cashSum + fieldCashSums.cardSum > 0) {
    t.set(db.collection('courier_cash_pending').doc(orderId), {
      orderId,
      courierUid: canonicalUid(courierId),
      cashSum: fieldCashSums.cashSum,
      cardSum: fieldCashSums.cardSum,
      orderTotal,
      module,
      attempts: 0,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  }

  const result = {
    ok: true,
    orderTotal,
    totalSubmitted,
    changeCredit,
    walletDebited: walletSum,
    newBalance: prevBalance - walletSum + changeCredit,
  };
  t.set(idemRef, {
    type: 'courierSubmitPayment',
    result,
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  return {
    done: false,
    result,
    normalized,
    orderTotal,
    totalSubmitted,
    changeCredit,
    walletSum,
    customerUid: customerRef.id,
    module,
  };
}

/**
 * `courierSubmitPaymentTx` — CHEKLANGAN QAYTA URINISH bilan (2026-10-08).
 *
 * Symptom: ikki parallel submit (ikki marta bosish / retry) emulator va
 * SDK contention'ida ba'zan HttpsError emas, XOM «Transaction is invalid or
 * closed» / ABORTED xatosi bilan yiqilardi (courier_orders_cf PARALLEL
 * tekshiruvlari 8 ta ishga tushirishdan 2 tasida) — kuryer ilovada
 * «internal» ko'rardi, pul esa allaqachon BIR marta to'g'ri harakatlangan.
 * Root cause: Admin SDK bitta `Transaction` obyektini qayta urinishlar
 * uchun qayta ishlatadi; ABORTED o'qishdan keyin oldingi urinishning
 * tugallanmagan `get`lari yopilgan tranzaksiyaga tushadi.
 * Fix: tranzaksiya funksiyasi to'liq idempotent (ichida `wallet_idempotency`
 * tekshiruvi), shuning uchun xom xatoda butun tranzaksiya qayta ishga
 * tushiriladi (3 marta, jitter); baribir bo'lmasa — saqlangan natija
 * qaytariladi (g'olib allaqachon yozgan), u ham yo'q bo'lsa `aborted` +
 * `CONTENTION_RETRY` (klient qayta uradi). HttpsError (biznes rad) —
 * darhol, qayta urinishsiz.
 * Regression: courier_orders_cf PARALLEL tekshiruvlari ketma-ket 5 marta.
 */
const COURIER_SUBMIT_TX_ATTEMPTS = 3;
async function runCourierSubmitTx(args) {
  let lastErr = null;
  for (let attempt = 1; attempt <= COURIER_SUBMIT_TX_ATTEMPTS; attempt += 1) {
    try {
      return await db.runTransaction((t) => courierSubmitPaymentTx(t, args));
    } catch (e) {
      if (e instanceof functions.https.HttpsError) throw e;
      lastErr = e;
      console.warn(JSON.stringify({
        action: 'courierSubmitPayment', orderId: args.orderId, result: 'retry',
        attempt, errorCode: 'TX_CONTENTION', message: String((e && e.message) || e).slice(0, 120),
      }));
      await new Promise((resolve) => setTimeout(resolve, 50 * attempt + Math.floor(Math.random() * 100)));
    }
  }
  const idem = await db.collection('wallet_idempotency').doc(`courier_submit_${args.orderId}`).get();
  if (idem.exists) {
    return { done: true, result: { ...(idem.data().result || { ok: true }), idempotent: true } };
  }
  console.error(JSON.stringify({
    action: 'courierSubmitPayment', orderId: args.orderId, result: 'failed',
    errorCode: 'CONTENTION_RETRY', message: String((lastErr && lastErr.message) || lastErr).slice(0, 200),
  }));
  throw new functions.https.HttpsError('aborted', 'CONTENTION_RETRY', { code: 'CONTENTION_RETRY' });
}

/**
 * Kuryer qo'lidagi naqd/karta → `courier_cash` ledger (inkassagacha).
 * Niyat `courier_cash_pending/{orderId}` hujjatida (to'lov tranzaksiyasida
 * yoziladi). Post muvaffaqiyatli bo'lsa hujjat o'chadi; yiqilsa qoladi va
 * takror chaqiruv / `courierCashPendingSweep` qayta uradi. `postEntry`
 * idempotent (`courierCash:{orderId}`) — ikki marta yozilmaydi.
 * Hisob kaliti har doim 12 raqam (998…) — receiveCourierCash bilan mos.
 * @returns {Promise<boolean>} post qilindi (yoki niyat yo'q)
 */
async function postCourierFieldCash(orderId) {
  const pRef = db.collection('courier_cash_pending').doc(orderId);
  const snap = await pRef.get();
  if (!snap.exists) return true;
  const p = snap.data() || {};
  const cashSum = Math.trunc(Number(p.cashSum) || 0);
  const cardSum = Math.trunc(Number(p.cardSum) || 0);
  const fieldCash = cashSum + cardSum;
  try {
    if (fieldCash > 0) {
      const courierCashUid = String(p.courierUid || '');
      await settlementLedger.postEntry(db, {
        idempotencyKey: `courierCash:${orderId}`,
        kind: 'courier_field_cash',
        refType: 'order',
        refId: orderId,
        postedBy: courierCashUid,
        postedRole: 'courier',
        legs: [
          { account: settlementLedger.courierCashAccount(courierCashUid), dr: fieldCash },
          { account: 'admin_clearing', cr: fieldCash },
        ],
      }, {
        mirrorBonus: false,
        meta: {
          module: p.module,
          orderTotal: p.orderTotal,
          cashSum,
          cardSum,
          method: cardSum > 0 && cashSum > 0 ? 'mixed' : (cardSum > 0 ? 'card' : 'cash'),
        },
      });
    }
    await pRef.delete();
    return true;
  } catch (e) {
    console.error(JSON.stringify({
      action: 'postCourierFieldCash', orderId, result: 'failed',
      errorCode: 'COURIER_CASH_LEDGER_FAILED', message: String((e && e.message) || e).slice(0, 200),
    }));
    try {
      await pRef.update({
        attempts: admin.firestore.FieldValue.increment(1),
        lastError: String((e && e.message) || e).slice(0, 200),
      });
    } catch (_) { /* niyat hujjati saqlanadi — keyingi sweeper urinadi */ }
    return false;
  }
}

/** R1: yiqilgan `courier_field_cash` postlarini qayta uradi (har 5 daqiqa). */
exports.courierCashPendingSweep = fnCaps.schedule(functions.runWith(fnCaps.scheduler()).pubsub, 'every 5 minutes')
  .onRun(async () => {
    const cutoff = admin.firestore.Timestamp.fromMillis(Date.now() - 60 * 1000);
    const snap = await db.collection('courier_cash_pending')
      .where('createdAt', '<', cutoff).limit(100).get();
    let ok = 0;
    let failed = 0;
    for (const d of snap.docs) {
      if (await postCourierFieldCash(d.id)) ok += 1; else failed += 1;
    }
    console.log(JSON.stringify({ action: 'courierCashPendingSweep', scanned: snap.size, ok, failed }));
    return null;
  });

/**
 * AVA Супермаркет «олиб келганда тўлаш» (эга 2026-12-08): курьер харидор айтган топшириш кодини ОЛДИН тасдиқлайди
 * (ИХТИЁРИЙ — харидор уйда бўлмаса кодсиз «Пулни олдим» ҳам ёпади; натижа deliveryCodeVerified'да)
 * { orderId, courierPhone, deliveryCode } → { ok, verified:true, already? }. Буюртма ЁПИЛМАЙДИ, пул ҳаракати йўқ;
 * кейин товар топширилади ва «Пулни олдим» (`courierSubmitPayment`, нақд/карта = cashDue). Хато уринишлар — мавжуд
 * қулф (5 → 15 дақиқа). Фақат шу буюртманинг (маршрутдаги, «етиб келдим») курьери.
 */
exports.courierVerifySmDeliveryCode = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Login required');
  }
  const orderId = String((data && data.orderId) || '');
  const courierId = canonicalUid(assertCourierPhone(data && data.courierPhone));
  if (canonicalUid(callerPhone(context)) !== courierId) {
    throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
  }
  await resolveAuthorizedCourierUid(data.courierPhone, COURIER_AUTH_MODES.finish);
  const ref = orderRefOrThrow(orderId);
  await courierAuth.assertOrderOnActiveRoute(courierId, orderId);
  const snap = await ref.get();
  const od = snap.exists ? (snap.data() || {}) : null;
  if (!od) throw new functions.https.HttpsError('not-found', 'ORDER_NOT_FOUND', { code: 'ORDER_NOT_FOUND' });
  courierAuth.assertOrderActionable(od, courierId, 'courierVerifySmDeliveryCode', orderId);
  if (String(od.subtype || '') !== 'supermarket' || od.payOnDelivery !== true || od.smDeliveryCodeRequired !== true) {
    throw new functions.https.HttpsError('failed-precondition', 'NOT_ON_DELIVERY_ORDER', { code: 'NOT_ON_DELIVERY_ORDER' });
  }
  if (String(od.fulfillmentStatus || '') !== 'arrived' || String(od.status || '') !== 'in_delivery') {
    throw new functions.https.HttpsError('failed-precondition', 'ARRIVE_FIRST', { code: 'ARRIVE_FIRST' });
  }
  const r = await supermarketApi.verifySmDeliveryCode({ orderId, code: data.deliveryCode, courierId });
  return { ok: true, verified: true, ...(r.already ? { already: true } : {}) };
});

exports.courierSubmitPayment = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Login required');
  }
  const orderId = String(data.orderId || '');
  const courierId = canonicalUid(assertCourierPhone(data.courierPhone)); // C-8
  if (canonicalUid(callerPhone(context)) !== courierId) {
    throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
  }
  // Huquq + egalik: avval tekshiruvsiz har kim ortiqcha «naqd»ni qaytim
  // sifatida o'z hamyoniga yoza olardi (`courier_auth.js`).
  await resolveAuthorizedCourierUid(data.courierPhone, COURIER_AUTH_MODES.finish);
  const linesIn = Array.isArray(data.lines) ? data.lines : [];
  const lat = data.lat != null ? Number(data.lat) : null;
  const lng = data.lng != null ? Number(data.lng) : null;

  const ref = orderRefOrThrow(orderId);
  await courierAuth.assertOrderOnActiveRoute(courierId, orderId);
  // Restoran buyurtmasida taom puli AVA niki EMAS (D-REST-1): bu yo'l uni
  // `courier_cash`/`admin_clearing` ga yozib, AVA ni sotuvchi qilib qo'yardi.
  {
    const guard = await ref.get();
    if (guard.exists && String((guard.data() || {}).type || '') === 'restaurant') {
      throw new functions.https.HttpsError('failed-precondition',
          'USE_RESTAURANT_COMPLETION', { code: 'USE_RESTAURANT_COMPLETION' });
    }
    // Бизнес буюртмасида ҳам товар пули AVA ники эмас — `courierCompleteBusinessOrder`.
    if (guard.exists && isBusinessOrder(guard.data())) {
      throw new functions.https.HttpsError('failed-precondition',
          'USE_BUSINESS_COMPLETION', { code: 'USE_BUSINESS_COMPLETION' });
    }
    // AVA Супермаркет (эга 2026-12-03): харидор айтган 6 рақамли код — тўғри бўлмаса якунлаб бўлмайди
    // (5 хато → 15 дақиқа қулф). Код талаб қилинмаган эски буюртма — аввалгидек.
    const gd = guard.exists ? (guard.data() || {}) : {};
    // «Олиб келганда тўлаш» (эга 2026-12-08): код ихтиёрий ва ОЛДИН алоҳида (`courierVerifySmDeliveryCode`) — бу ерда
    // текширилмайди (кодсиз ҳам ёпилади, deliveryCodeVerified қайд қилинади). Ҳамён буюртмаси — аввалгидек (код шу чақирувда).
    if (String(gd.subtype || '') === 'supermarket' && gd.smDeliveryCodeRequired === true && gd.payOnDelivery !== true) {
      await supermarketApi.verifySmDeliveryCode({ orderId, code: data.deliveryCode, courierId });
    }
  }
  const tx = await runCourierSubmitTx({
    ref, orderId, courierId, linesIn, lat, lng,
  });
  if (tx.done) {
    // Takror chaqiruv: avvalgi urinishda ledger posti yiqilgan bo'lsa, tiklaymiz
    // (niyat hujjati bor bo'lsa; postEntry idempotent).
    if (tx.result && tx.result.idempotent) await postCourierFieldCash(orderId);
    return tx.result;
  }
  const {
    normalized, orderTotal, totalSubmitted, changeCredit, walletSum, customerUid,
  } = tx;
  const { newBalance } = tx.result;

  let cashSum = 0;
  let cardSum = 0;
  const productLines = [];
  for (let i = 0; i < normalized.length; i += 1) {
    const line = normalized[i];
    const kind = String(line.kind || '').toLowerCase();
    const amount = parseInt(String(line.amount || 0), 10);
    if (kind === 'cash') cashSum += amount;
    else if (kind === 'card') cardSum += amount;
    else if (kind === 'product') productLines.push(line);
  }

  // Курьер қўлидаги нақд/карта → courier_cash (инкассациягача).
  await postCourierFieldCash(orderId);

  const receiptLines = [];
  receiptLines.push(
    `Буюртма ${orderTotal} сўм — қабул қилинди ва тўланди.${
      changeCredit > 0 ? ` Қайтим ${changeCredit} сўм кошелёкка.` : ''
    }`,
  );
  receiptLines.push('Тўлов турлари:');
  if (walletSum > 0) receiptLines.push(`  💼 Кошелёкдан: ${walletSum} сўм`);
  if (cashSum > 0) receiptLines.push(`  💵 Нақд: ${cashSum} сўм`);
  if (cardSum > 0) receiptLines.push(`  💳 Карта: ${cardSum} сўм`);
  if (productLines.length > 0) {
    receiptLines.push('  📦 Маҳсулотлар:');
    for (let i = 0; i < productLines.length; i += 1) {
      const p = productLines[i];
      const label = String(p.productLabel || p.productCode || 'Маҳсулот');
      const unit = String(p.unit || '').trim();
      receiptLines.push(
        `     • ${label}: ${p.qty}${unit ? ` ${unit}` : ''} × ${p.unitPrice} = ${p.amount} сўм`,
      );
    }
  }
  receiptLines.push(`Жами тўланди: ${totalSubmitted} сўм`);
  if (walletSum > 0 || changeCredit > 0) {
    const oldBalance = newBalance + walletSum - changeCredit;
    receiptLines.push('💼 Мижоз кошелёги:');
    receiptLines.push(`  💼 Эски қолдиқ: ${oldBalance} сўм`);
    if (changeCredit > 0) {
      receiptLines.push(`  🔁 Қайтим (+): ${changeCredit} сўм`);
    }
    if (walletSum > 0) {
      receiptLines.push(`  💼 Кошелёкдан (−): ${walletSum} сўм`);
    }
    receiptLines.push(`  💼 Янги қолдиқ: ${newBalance} сўм`);
  }
  receiptLines.push('✅ Битим якунланди.');

  try {
    await notifyUserInApp({
      userId: customerUid,
      title: '✅ Буюртма якунланди',
      body: receiptLines.join('\n'),
      category: 'order',
      source: 'payment_receipt',
      dataType: 'order_payment',
      screen: 'profile',
      // Лентада шу буюртма тарихига қўшилади (аввал `orderId`сиз эди).
      extraNews: { orderId },
      extraData: { orderId, changeCredited: String(changeCredit) },
    });
  } catch (e) {
    console.error('courierSubmitPayment receipt push:', e.message || e);
  }

  return tx.result;
});

// W-2 / 17-band (ega 2026-11-28): eski `requestPayout` (payout_requests arizasi) manbadan olib tashlandi;
// mavjud `pending` arizalar `confirmPayout`/`rejectPayout` bilan yopiladi.

/** Админ: нақд чиқаришни тасдиқлаш */
// Тўловни тасдиқлаш/рад этиш — админ панелдаги «Молия» бўлими каби фақат
// finance ва superadmin (SoD). Аввал CF admin/dispatcher'ни қабул қилиб,
// бўлимни кўрадиган finance'ни рад этарди — роллар тескари эди. auditor —
// фақат ўқийди.
const PAYOUT_DECIDER_ROLES = ['finance', 'superadmin'];

exports.confirmPayout = functions.https.onCall(async (data, context) => {
  const { uid: adminUid, role: adminRole } = await requireCallerRole(
    context,
    PAYOUT_DECIDER_ROLES,
    'Finance role required',
  );

  const requestId = String(data.requestId || '');
  if (!requestId) {
    throw new functions.https.HttpsError('invalid-argument', 'requestId required');
  }

  const idempotencyKey = `payout_confirm_${requestId}`;
  const existing = await db.collection('wallet_idempotency').doc(idempotencyKey).get();
  if (existing.exists) {
    return existing.data().result || { ok: true, duplicate: true };
  }

  // Ikkinchi tasdiq (ega 2026-12-07): summa chegaradan katta bo'lsa — finance_approvals pending.
  const pre = await db.collection('payout_requests').doc(requestId).get();
  if (pre.exists && (pre.data() || {}).status === 'pending') {
    const p = pre.data() || {};
    const target = String(p.userPhone || '');
    financeGuards.assertNotSelfOperation(context, target, { action: 'confirmPayout', extraCallerIds: [adminUid] });
    const pending = await maybeRequestFinanceApproval({
      kind: 'confirmPayout', action: 'payout_confirm', opId: idempotencyKey, userUid12: target,
      amount: parseInt(String(p.amount || 0), 10) || 0, callerUid: adminUid, callerRole: adminRole,
      reason: '', params: { requestId },
    });
    if (pending) return pending;
  }

  return runConfirmPayoutOp({ adminUid, adminRole, requestId, context });
});

/**
 * To'lov arizasini bajarish (confirmPayout yadrosi). `approval` berilsa — ikkinchi tasdiq yo'li:
 * so'rov shu tasdiqlovchi egallagan `pending` ekani AYNI tx da tekshiriladi va `approved` qilinadi.
 */
async function runConfirmPayoutOp({
  adminUid, adminRole, requestId, context = null, approval = null, approverNote = '',
}) {
  const reqRef = db.collection('payout_requests').doc(requestId);
  const idempotencyKey = `payout_confirm_${requestId}`;
  const idemRef = db.collection('wallet_idempotency').doc(idempotencyKey);

  await db.runTransaction(async (t) => {
    const idemSnap = await t.get(idemRef);
    if (approval) await financeGuards.assertApprovalClaimedInTx(t, approval.id, adminUid);
    if (idemSnap.exists) {
      if (approval) financeGuards.markApprovedInTx(t, approval.id, adminUid, adminRole);
      return;
    }

    const reqSnap = await t.get(reqRef);
    if (!reqSnap.exists) {
      throw new functions.https.HttpsError('not-found', 'request not found');
    }
    const req = reqSnap.data();
    if (req.status !== 'pending') {
      throw new functions.https.HttpsError('failed-precondition', 'not pending');
    }

    const uid = String(req.userPhone || '');
    // Ega 2026-12-07: finance o'z to'lov arizasini o'zi tasdiqlamaydi (9/12 alias bilan).
    financeGuards.assertNotSelfOperation(context, uid, { action: 'confirmPayout', extraCallerIds: [adminUid] });
    const amount = parseInt(String(req.amount || 0), 10);
    if (approval && (approval.target !== uid || approval.amount !== amount)) {
      throw financeGuards.fail('FINANCE_OPID_CONFLICT', 'failed-precondition');
    }
    const userRef = db.collection('users').doc(uid);
    const userSnap = await t.get(userRef);
    const userData = userSnap.exists ? (userSnap.data() || {}) : {};
    if (!payoutKycOk(userData)) {
      // Эга 2026-11-29: админга аниқ сабаб — код + етишмаётган майдонлар (`missing`).
      throw new functions.https.HttpsError(
          'failed-precondition',
          'Payout KYC: foydalanuvchida ism (kamida 2 harf) yoki tug\'ilgan sana yetishmaydi — '
          + 'profilni to\'ldirsin yoki admin payoutKycVerified belgisini qo\'ysin',
          {
            code: 'PAYOUT_KYC_REQUIRED',
            missing: [
              ...(String(userData.name || '').trim().length >= 2 ? [] : ['name']),
              ...(userData.birthDate != null && String(userData.birthDate).length >= 4 ? [] : ['birthDate']),
            ],
          });
    }
    // Yangi qurilma tasdiqlanganidan 24 s — to'lov ham bajarilmaydi (ega 2026-11-28).
    if (isDeviceTrustLimited(userData)) {
      throw new functions.https.HttpsError(
          'failed-precondition',
          'Yangi qurilma: pul yechish 24 soatga cheklangan.',
          { code: 'device_trust_limited', messages: deviceSecurity.messagesFor('DEVICE_TRUST_LIMITED') });
    }
    const prev = userData.bonusBalance || 0;
    if (prev < amount) {
      throw new functions.https.HttpsError('failed-precondition', 'insufficient_balance');
    }
    const next = prev - amount;
    const ledgerId = db.collection('users').doc(uid).collection('wallet_ledger').doc().id;

    // Ledger ko'zgusi (READ fazasi) — naqd echish: funding = admin_cash.
    const bonusCtx = await settlementLedger.prepareBonusInTx(t, db, uid, {
      idempotencyKey,
      fundingAccount: 'admin_cash',
    });

    t.set(userRef, {
      bonusBalance: next,
      balanceUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });

    t.set(userRef.collection('wallet_ledger').doc(ledgerId), {
      type: 'payout_paid',
      amount: -amount,
      module: 'admin',
      refType: 'payout_request',
      refId: requestId,
      meta: {},
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      createdBy: adminUid,
    });

    // Ledger ko'zgusi (WRITE fazasi) — Dr passenger_credit / Cr admin_cash.
    settlementLedger.commitBonusInTx(t, bonusCtx, {
      delta: -amount,
      kind: 'payout_paid',
      refType: 'payout_request',
      refId: requestId,
      meta: { module: 'admin' },
      postedBy: adminUid,
      postedRole: adminRole,
    });

    t.update(reqRef, {
      status: 'completed',
      processedAt: admin.firestore.FieldValue.serverTimestamp(),
      processedBy: adminUid,
    });

    // admin_audit — ledger yozuvi bilan AYNI tranzaksiyada (ega 2026-12-07, 41-band).
    financeGuards.writeAuditInTx(t, {
      action: 'payout_confirm', actor: adminUid, actorRole: adminRole, target: uid,
      amount, opId: idempotencyKey, extra: { requestId, ...financeApprovalAuditExtra(approval, approverNote) },
    });
    if (approval) financeGuards.markApprovedInTx(t, approval.id, adminUid, adminRole);

    t.set(idemRef, {
      type: 'confirmPayout',
      result: { ok: true, ledgerId },
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  });

  return { ok: true };
}

// ════════════════════════════════════════════════════════════════
// АНОМАЛИЯ ДЕТЕКТОРИ — settings/anomaly_settings
// ════════════════════════════════════════════════════════════════

const ANOMALY_SETTINGS_DEFAULTS = {
  anomalyAmountThreshold: 100000,
  maxWithdrawalPerUser: 1000000,
  maxWithdrawalPerHour: 1000000,
  anomalyNotificationEnabled: true,
};

async function getAnomalySettings() {
  const doc = await db.collection('settings').doc('anomaly_settings').get();
  if (!doc.exists) {
    return { ...ANOMALY_SETTINGS_DEFAULTS };
  }
  const d = doc.data() || {};
  return {
    anomalyAmountThreshold: Number(d.anomalyAmountThreshold)
      || ANOMALY_SETTINGS_DEFAULTS.anomalyAmountThreshold,
    maxWithdrawalPerUser: Number(d.maxWithdrawalPerUser)
      || ANOMALY_SETTINGS_DEFAULTS.maxWithdrawalPerUser,
    maxWithdrawalPerHour: Number(d.maxWithdrawalPerHour)
      || ANOMALY_SETTINGS_DEFAULTS.maxWithdrawalPerHour,
    anomalyNotificationEnabled: d.anomalyNotificationEnabled !== false,
  };
}

async function sendAnomalyTelegramMessage(text) {
  const cfg = (typeof functions.config === 'function' && functions.config().telegram) || {};
  const token = String(process.env.TELEGRAM_BOT_TOKEN || cfg.bot_token || '').trim();
  const chatId = String(process.env.TELEGRAM_ADMIN_CHAT_ID || cfg.admin_chat_id || '').trim();
  if (!token || !chatId) {
    console.log('anomaly telegram skipped (no bot token/chat id)');
    return false;
  }
  try {
    await axios.post(
      `https://api.telegram.org/bot${token}/sendMessage`,
      { chat_id: chatId, text, parse_mode: 'HTML' },
      { timeout: 15000 },
    );
    return true;
  } catch (err) {
    console.error('anomaly telegram error:', err.message || err);
    return false;
  }
}

/** wallet_ledger яратилганда катта сумма — risk_events + Telegram. */
exports.detectAnomaly = functions.runWith(fnCaps.trigger()).firestore
  .document('users/{userId}/wallet_ledger/{ledgerId}')
  .onCreate(async (snap, context) => {
    const data = snap.data() || {};
    const amount = Math.abs(Number(data.amount || 0));
    const userId = context.params.userId;
    const ledgerId = context.params.ledgerId;
    const settings = await getAnomalySettings();

    if (amount < settings.anomalyAmountThreshold) {
      return null;
    }

    const ledgerType = String(data.type || '');
    const createdBy = String(data.createdBy || '');
    const message = `Аномалия: ${amount.toLocaleString('uz-UZ')} сўм (${ledgerType})`;

    await db.collection('risk_events').add({
      userId,
      type: 'wallet_anomaly',
      severity: 'high',
      status: 'open',
      deviceId: '',
      message,
      meta: {
        ledgerId,
        amount,
        threshold: settings.anomalyAmountThreshold,
        ledgerType,
        createdBy,
      },
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });

    if (!settings.anomalyNotificationEnabled) {
      return null;
    }

    const tgText = [
      '⚠️ <b>Аномалия (кошелёк)</b>',
      `User: <code>${userId}</code>`,
      `Сумма: <b>${amount.toLocaleString('uz-UZ')}</b> сўм`,
      `Тип: ${ledgerType}`,
      `Чеги: ${settings.anomalyAmountThreshold.toLocaleString('uz-UZ')} сўм`,
    ].join('\n');
    await sendAnomalyTelegramMessage(tgText);
    return null;
  });

// Birthday bonus (эга 2026-12-07, P0): фақат admin/superadmin, сервер «бугун туғилган кун» ойнаси (D0), сумма —
// settings/birthday_bonus (версияли, ёзиш фақат adminSetBirthdayBonusAmount + admin_audit), чек 10 000. birthday_bonus.js
require('./birthday_bonus').attachBirthdayBonus(exports, {
  functions, db, admin, requireCallerRoles, requireCallerRole, financeGuards, settlementLedger, digits, userUid,
});

/** Админ: мой/фильтр каталоги upsert (client isAdmin() ишончсиз). */
exports.adminUpsertOilCatalogItem = functions.https.onCall(async (data, context) => {
  if (!context || !context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Login required');
  }
  const adminPhone = String((data && data.adminPhone) || '');
  await assertOilCatalogEditor(adminPhone, context);

  const idIn = String((data && data.id) || '').trim();
  const name = String((data && data.name) || '').trim();
  const price = parseInt(String((data && data.price) ?? ''), 10);
  if (!name) {
    throw new functions.https.HttpsError('invalid-argument', 'name required');
  }
  if (!Number.isFinite(price) || price < 0) {
    throw new functions.https.HttpsError('invalid-argument', 'price required');
  }

  const kind = String((data && data.kind) || 'oil') === 'filter' ? 'filter' : 'oil';
  const ref = idIn
    ? db.collection('oil_change_catalog').doc(idIn)
    : db.collection('oil_change_catalog').doc();

  const payload = {
    kind,
    name,
    meta: String((data && data.meta) || ''),
    reason: String((data && data.reason) || ''),
    price,
    imageUrl: String((data && data.imageUrl) || ''),
    specs: (data && data.specs && typeof data.specs === 'object') ? data.specs : {},
    sortOrder: parseInt(String((data && data.sortOrder) ?? '0'), 10) || 0,
    active: data && data.active === false ? false : true,
    must: !!(data && data.must),
    dust: !!(data && data.dust),
    gas: !!(data && data.gas),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  };

  const existing = await ref.get();
  if (!existing.exists) {
    payload.createdAt = admin.firestore.FieldValue.serverTimestamp();
  }
  await ref.set(payload, { merge: true });
  return { ok: true, id: ref.id };
});

exports.adminDeleteOilCatalogItem = functions.https.onCall(async (data, context) => {
  if (!context || !context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Login required');
  }
  await assertOilCatalogEditor(String((data && data.adminPhone) || ''), context);
  const id = String((data && data.id) || '').trim();
  if (!id) {
    throw new functions.https.HttpsError('invalid-argument', 'id required');
  }
  await db.collection('oil_change_catalog').doc(id).delete();
  return { ok: true };
});

exports.adminSeedOilCatalog = functions.https.onCall(async (data, context) => {
  if (!context || !context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Login required');
  }
  await assertOilCatalogEditor(String((data && data.adminPhone) || ''), context);

  const col = db.collection('oil_change_catalog');
  const existing = await col.limit(1).get();
  if (!existing.empty) {
    return { ok: true, seeded: 0, message: 'already_exists' };
  }

  const items = Array.isArray(data && data.items) ? data.items : [];
  if (!items.length) {
    throw new functions.https.HttpsError('invalid-argument', 'items required');
  }

  const batch = db.batch();
  let n = 0;
  for (const raw of items) {
    const id = String((raw && raw.id) || '').trim();
    if (!id) continue;
    const ref = col.doc(id);
    batch.set(ref, {
      kind: String((raw && raw.kind) || 'oil') === 'filter' ? 'filter' : 'oil',
      name: String((raw && raw.name) || id),
      meta: String((raw && raw.meta) || ''),
      reason: String((raw && raw.reason) || ''),
      price: parseInt(String((raw && raw.price) ?? '0'), 10) || 0,
      imageUrl: '',
      specs: (raw && raw.specs && typeof raw.specs === 'object') ? raw.specs : {},
      sortOrder: n,
      active: true,
      must: !!(raw && raw.must),
      dust: !!(raw && raw.dust),
      gas: !!(raw && raw.gas),
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    n += 1;
  }
  await batch.commit();
  return { ok: true, seeded: n };
});

async function assertOilCatalogEditor(operatorPhone, context) {
  if (!context || !context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Login required');
  }
  const tokenPhone = String(
    context.auth.token.phone_number || '').replace(/\D/g, '');
  const opDigits = digits(operatorPhone);
  // `assertAdmin` bilan bir xil: rol faqat token telefoni bo'yicha
  // (anonim sessiya klient yuborgan raqam bilan kira olmasin).
  if (!tokenPhone) {
    throw new functions.https.HttpsError('permission-denied', 'Phone login required');
  }
  const phoneForLookup = tokenPhone;
  if (opDigits) {
    const canonOp = canonicalUid(opDigits);
    const canonTok = canonicalUid(tokenPhone);
    if (canonOp !== canonTok && opDigits !== tokenPhone) {
      throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
    }
  }
  const found = await findUserDocByPhone(phoneForLookup);
  if (!found) {
    throw new functions.https.HttpsError('permission-denied', 'User not found');
  }
  const role = (found.snap.data() || {}).role || 'user';
  // Эга 2026-12-07: dispatcher ЭМАС (доира «A»); auditor ҳам ЭМАС — аудитор фақат кўради, ёзмайди (SoD, эга «ҳа»).
  if (!['admin', 'superadmin', 'finance'].includes(role)) {
    throw new functions.https.HttpsError('permission-denied', 'Not allowed');
  }
  return found.docId;
}

const carProfileBonus = require('./car_profile_bonus');

/** Foydalanuvchi: profil avtomobilini birinchi marta to'liq kiritganda bonus. */
exports.claimCarProfileBonus = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Login required');
  }

  const caller = callerPhone(context);
  const uid = userUid(caller);
  if (!uid || uid.length < 9) {
    throw new functions.https.HttpsError('permission-denied', 'Phone required');
  }

  // Эга 2026-12-24 (D4 «ҳа»): эски профил машинаси бонуси «AVA оилавий бонус» машина бонуси билан АЛМАШТИРИЛДИ — доимий ёпиқ.
  // `settings/oil_change.carProfileBonusEnabled` (админ клиенти аудитсиз ёза олади, SPEC §13-8) энди қайта ёқа олмайди.
  // Код эски илова танийдиган CAR_BONUS_PAUSED (§26), асл сабаб — `reason`.
  if (carProfileBonus.CAR_PROFILE_BONUS_RETIRED) {
    console.log(JSON.stringify({ action: 'claimCarProfileBonus', result: 'rejected', errorCode: 'CAR_BONUS_RETIRED' }));
    throw new functions.https.HttpsError('failed-precondition', 'car_bonus_paused', { code: 'CAR_BONUS_PAUSED', reason: 'CAR_BONUS_RETIRED' });
  }
  let bonusCfg = carProfileBonus.carProfileBonusSettings(null);
  try {
    const settingsSnap = await db.collection('settings').doc('oil_change').get();
    bonusCfg = carProfileBonus.carProfileBonusSettings(settingsSnap.exists ? settingsSnap.data() : null);
  } catch (e) {
    console.error(JSON.stringify({
      action: 'claimCarProfileBonus', result: 'failed', errorCode: 'CAR_BONUS_SETTINGS_READ_FAILED',
    }));
  }
  if (!bonusCfg.enabled) {
    console.log(JSON.stringify({ action: 'claimCarProfileBonus', result: 'rejected', errorCode: 'CAR_BONUS_PAUSED' }));
    throw new functions.https.HttpsError('failed-precondition', 'car_bonus_paused', { code: 'CAR_BONUS_PAUSED' });
  }
  const amount = bonusCfg.amount;

  const userRef = db.collection('users').doc(uid);
  const claimRef = userRef.collection('car_profile_bonus_claims').doc('v1');
  const ledgerRef = userRef.collection('wallet_ledger').doc('car_profile_bonus_v1');
  const idemKey = `car_profile_bonus_${uid}_v1`;
  const idemRef = db.collection('wallet_idempotency').doc(idemKey);

  const existing = await idemRef.get();
  if (existing.exists) {
    return existing.data().result || { ok: true, duplicate: true };
  }
  // Ega 2026-12-06: darvoza yoqilsa bonus faqat Telegram orqali tasdiqlangan raqamga (takror chaqiruv —
  // yuqorida idempotent javob, darvozaga yetmaydi).
  await phoneGate.assertVerifiedFor(uid, 'claimCarProfileBonus');

  let txDup = null;
  const out = await db.runTransaction(async (t) => {
    const idemSnap = await t.get(idemRef);
    if (idemSnap.exists) {
      txDup = idemSnap.data().result;
      return null;
    }
    const claimSnap = await t.get(claimRef);
    if (claimSnap.exists) {
      const result = { ok: true, duplicate: true, credited: 0, uid };
      t.set(idemRef, {
        type: 'claimCarProfileBonus',
        result,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      return result;
    }

    const userSnap = await t.get(userRef);
    if (!userSnap.exists) {
      throw new functions.https.HttpsError('not-found', 'user not found');
    }
    const ud = userSnap.data() || {};
    const model = String(ud.carModel || '').trim();
    const color = String(ud.carColor || '').trim();
    const plate = String(ud.carPlate || '').trim();
    const seats = parseInt(String(ud.carSeats ?? 0), 10) || 0;
    if (!model || !color || !plate || seats <= 0) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'car_profile_incomplete',
      );
    }

    const prev = (ud.bonusBalance) || 0;
    const next = prev + amount;

    const bonusCtx = await settlementLedger.prepareBonusInTx(t, db, uid, {
      idempotencyKey: idemKey,
    });

    t.set(claimRef, {
      amount,
      status: 'granted',
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    t.set(ledgerRef, {
      type: 'car_profile_bonus',
      amount,
      module: 'oil_change',
      refType: 'car_profile_bonus',
      refId: 'v1',
      meta: { note: 'Profil avtomobili bonus' },
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      createdBy: uid,
    });
    t.set(userRef, {
      bonusBalance: next,
      balanceUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });

    settlementLedger.commitBonusInTx(t, bonusCtx, {
      delta: amount,
      kind: 'car_profile_bonus',
      refType: 'car_profile_bonus',
      refId: 'v1',
      meta: { module: 'oil_change' },
      postedBy: uid,
      postedRole: 'user',
    });

    const result = { ok: true, credited: amount, uid };
    t.set(idemRef, {
      type: 'claimCarProfileBonus',
      result,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    return result;
  });

  if (txDup) return txDup;
  return out;
});

async function findUserDocByPhone(rawPhone) {
  const candidates = [];
  const canon = canonicalUid(rawPhone);
  const d = digits(rawPhone);
  candidates.push(canon, d);
  if (d.length >= 12 && d.startsWith('998')) {
    candidates.push(d.substring(3));
  }
  if (d.length === 9) {
    candidates.push(`998${d}`);
  }
  const seen = new Set();
  for (const id of candidates) {
    if (!id || id.length < 9 || seen.has(id)) continue;
    seen.add(id);
    const snap = await db.collection('users').doc(id).get();
    if (snap.exists) return { snap, docId: id };
  }
  return null;
}

/** Auth/binding callables — Europe (UZ + Firestore eur3 ga yaqinroq). */
// Эга 2026-12-04: ҳар чақирувда ЯНГИ builder. firebase-functions v1 да `runWith` builder'ни ўзгартиради (mutate) —
// умумий `functions.region(...)` нусхаси checkDeviceBinding'нинг `minInstances: 1` ини кейин эълон қилинган ҳамма
// функцияга юқтирарди (11 та қурилма функцияси доим уйғоқ — ойлик ортиқча тўлов). Энди ҳар функция фақат ўз
// runWith созламасини олади; доим уйғоқлик фақат ўзида ёзилганда (checkDeviceBinding, createPhoneSession).
const authRegion = () => functions.region('europe-west1');
const authFunctions = Object.freeze({
  runWith: (opts) => authRegion().runWith(opts),
  get https() { return authRegion().https; },
});

/**
 * Эга 2026-12-15 («янги модел бўлса ҳам автомат тасдиқланиши шарт»; хавф айтилгач — «тегсаям талабимни бажар»):
 * «Қурилма тасдиқлари» режими `auto` бўлса ҲАР ҚАНДАЙ янги қурилма (бошқа модел ҳам) ўзи тасдиқланади.
 * Чақирувчи шартлари: имтиёзли рақам эмас, веб эмас (веб — фақат QR), эгаси «Йўқ» деган фаол блок йўқ.
 * Эски сўровлар ёпилади, ҳисоб эгасига «Янги қурилма тасдиқланди» хабари кетади (24 с чеклов 12-02 дан бери йўқ).
 */
const RESOLUTION_ANY_DEVICE_AUTO = 'any_device_auto';
async function autoApproveAnyDevice({ phone, dev, fingerprint, evBase, label, prevHash }) {
  await forceDeviceBindingLink({
    device: dev, phone, verifiedMethod: RESOLUTION_ANY_DEVICE_AUTO, fingerprint,
    event: { ...evBase, action: RESOLUTION_ANY_DEVICE_AUTO, result: 'linked', prevHash: prevHash || '' },
  });
  let resolved = [];
  try {
    resolved = await deviceSec.resolveRequestsOnReinstall({
      phone, hash: dev.key, fingerprint, resolution: RESOLUTION_ANY_DEVICE_AUTO,
    });
  } catch (e) {
    console.error(JSON.stringify({ action: 'any_device_auto_resolve_failed', err: String(e && e.message) }));
  }
  await deviceSec.notifyAccount(phone, 'approved', { label, at: deviceSecurity.tashkentTime(Date.now()) },
    { dataType: 'device_approved' });
  console.log(JSON.stringify({
    action: RESOLUTION_ANY_DEVICE_AUTO, result: 'linked', phoneTail: phone.slice(-4),
    hadBinding: Boolean(prevHash), resolvedRequests: resolved.length,
  }));
  return trustedDevicePayload(phone, { autoApproved: true });
}

/** Composite fingerprint: login oldin qurilma ↔ telefon tekshiruvi. */
exports.checkDeviceBinding = authFunctions
  .runWith({ timeoutSeconds: 60, memory: '256MB', minInstances: 1 })
  .https.onCall(async (data, context) => {
  // Client til ekranidan cold-start warmup.
  if (data && data.warmup === true) {
    return { status: 'warmup', ok: true };
  }

  const phone = canonicalUid(data.phone || '');
  const hash = String(data.deviceFingerprintHash || '').trim().toLowerCase();

  if (phone.length < 12) {
    throw new functions.https.HttpsError('invalid-argument', 'Telefon raqami noto\'g\'ri');
  }
  if (!isValidFingerprintHash(hash)) {
    throw new functions.https.HttpsError('invalid-argument', 'deviceFingerprintHash noto\'g\'ri');
  }

  // Kompyuter brauzeri raqam bilan kirmaydi va ro'yxatdan o'tmaydi — faqat telefondagi QR
  // (ega 2026-12-01). Aks holda bog'lanish brauzerga ko'chib, telefon «asosiy»likdan chiqardi.
  if (deviceSecurity.isWebFingerprint(deviceSecurity.cleanFingerprint(data.fingerprint))) {
    // Firestore'ga yozilmaydi (auth'siz chaqiruv — yozuv spami/narx, §37); faqat log.
    console.log(JSON.stringify({
      action: 'attempt_web_number_login', result: 'refused_qr_only', phoneTail: phone.slice(-4),
    }));
    return {
      status: 'web_qr_only',
      code: 'WEB_QR_ONLY',
      messages: deviceSecurity.messagesFor('WEB_QR_ONLY'),
      message: 'Kompyuterda faqat telefondagi AVA orqali QR bilan kiriladi.',
    };
  }

  const cfg = await deviceSecCfg.get();
  // App Check (ega 2026-12-06): standart `monitor` — faqat log, rad etmaydi.
  await deviceSecCfg.checkAppCheck(context, 'checkDeviceBinding', cfg);
  // Xom hash → kalit (saqlash ID'si); eski hujjat — o'tish davrida (device_binding_keys.js).
  const dev = await resolveDevice(hash, cfg);
  const bindingRef = db.collection('device_bindings').doc(dev.docId);
  const binding = dev.snap.exists ? (dev.snap.data() || {}) : null;

  if (binding) {
    if (deviceBindingBlocked(binding)) {
      const until = binding.blockedUntil;
      const retryAfterMs = until && typeof until.toDate === 'function'
        ? Math.max(0, until.toDate().getTime() - Date.now())
        : DEVICE_BINDING_BLOCK_MS;
      return {
        status: 'blocked',
        failedAttempts: binding.failedAttempts || 0,
        retryAfterMs,
        selfServeHint: 'use_correct_phone_or_wait',
        message:
          'Qurilma vaqtincha cheklangan. To\'g\'ri raqam bilan kiring yoki birozdan keyin qayta urinib ko\'ring.',
      };
    }

    const boundPhone = canonicalUid(binding.phone || '');
    if (boundPhone === phone) {
      // Haqiqiy ANDROID_ID (`ssaid`, APK 135+) saqlangan fingerprint'da bo'lmasa — bir marta qo'shiladi:
      // keyingi qayta o'rnatishda «ўша телефон» shu bilan taniladi (2026-12-03). Hash o'zgarmaydi.
      const ssaidNow = String((deviceSecurity.cleanFingerprint(data.fingerprint) || {}).ssaid || '').trim();
      const storedFp = binding.fingerprint && typeof binding.fingerprint === 'object' ? binding.fingerprint : {};
      // Saqlashda himoyalangan ko'rinishda (2026-12-06): xom ANDROID_ID hujjatga yozilmaydi.
      const ssaidPatch = ssaidNow && !String(storedFp.ssaid || '').trim()
        ? { fingerprint: { ssaid: deviceKeys.protectSecret('ssaid', ssaidNow) } }
        : {};
      await bindingRef.set({
        lastSeenAt: admin.firestore.FieldValue.serverTimestamp(),
        failedAttempts: 0,
        isBlocked: false,
        blockedUntil: admin.firestore.FieldValue.delete(),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        ...ssaidPatch,
      }, { merge: true });

      // Auth token шу жавобда — bootstrap 2-чи CF чақирувини кутмайди.
      return trustedDevicePayload(phone);
    }
  }

  // ── Bu yerdan pastda: ishonchli bo'lmagan urinish (ega 2026-11-28) ──
  // Avto-tasdiq yo'q: yangi qurilma faqat bog'langan qurilma («Бу сизми?») yoki admin ko'rigi
  // bilan kiradi. Har urinish auditda, rate limit (telefon/qurilma/IP), «Йўқ» → 24 s blok.
  const fingerprint = deviceSecurity.cleanFingerprint(data.fingerprint);
  const ipKey = deviceSecurity.ipKeyOf(context);
  const city = deviceSecurity.approxCityOf(context);
  const label = deviceSecurity.deviceLabelOf(fingerprint);
  const platform = deviceSecurity.platformOf(fingerprint);
  // Audit/rate/blok — kalit bilan (xom hash yozilmaydi). Migratsiyadan oldingi blok — eski xom ID.
  const evBase = { phone, hash: dev.key, ipKey, city, label, platform, actor: 'new_device' };

  await deviceSec.enforceRateLimits({ phone, hash: dev.key, ipKey });

  const denial = await deviceSec.getDenialAny(phone, [dev.key, cfg.legacyRawKeysAccepted ? dev.raw : '']);
  if (denial.blocked) {
    await deviceSec.logEvent({ ...evBase, action: 'attempt_denied_device', result: 'blocked_24h' });
    return {
      status: 'blocked',
      reason: 'owner_rejected',
      retryAfterMs: Math.max(0, denial.untilMs - Date.now()),
      selfServeHint: 'owner_rejected',
      code: 'DEVICE_DENIED_24H',
      messages: deviceSecurity.messagesFor('DEVICE_DENIED_24H'),
      message: 'Bu qurilmadan kirish hisob egasi tomonidan rad etildi.',
    };
  }

  const privileged = await deviceSec.isPrivilegedPhone(phone);
  const autoHonored = await isDeviceBindingAutoApproveEnabled(privileged);

  if (binding && canonicalUid(binding.phone || '')) {
    // Qurilma BOSHQA raqamga bog'langan. Эга 2026-12-20: бу ҳолатда АДМИН ТАСДИҒИ ҚОЛАДИ (авто эмас).
    if (autoHonored) {
      await forceDeviceBindingLink({
        device: dev, phone, verifiedMethod: 'admin_auto', fingerprint,
        event: { ...evBase, action: 'emergency_auto_approved' },
      });
      await deviceSec.markTrustLimited(phone, 'emergency_auto_approve');
      return trustedDevicePayload(phone, { autoApproved: true });
    }

    const failedAttempts = (binding.failedAttempts || 0) + 1;
    const block = failedAttempts >= DEVICE_BINDING_MAX_FAILED;
    const patch = {
      failedAttempts,
      isBlocked: block,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    };
    if (block) {
      patch.blockedUntil = admin.firestore.Timestamp.fromDate(
        new Date(Date.now() + DEVICE_BINDING_BLOCK_MS),
      );
    }
    await bindingRef.set(patch, { merge: true });
    await deviceSec.logEvent({
      ...evBase, action: 'attempt_device_bound_other_phone', result: block ? 'blocked' : 'refused',
      prevPhone: canonicalUid(binding.phone || ''),
    });
    if (await deviceSec.accountExists(phone)) {
      await deviceSec.notifyAttempt({ phone, label, city });
    }

    return {
      status: 'device_bound_other_phone',
      failedAttempts,
      selfServeHint: 'use_bound_phone',
      message: block
        ? 'Qurilma vaqtincha cheklangan. To\'g\'ri raqam bilan kiring yoki birozdan keyin qayta urinib ko\'ring.'
        : 'Bu qurilma boshqa raqamga bog\'liq. Shu qurilmaga biriktirilgan raqam bilan kiring.',
    };
  }

  // Qurilma bog'lanmagan (yoki eski bog'lanishi bo'shatilgan — `phone: ''`).
  // Alias — kalit bilan taqqoslanadi (eski alias xom qiymatda bo'lsa ham kalitga keltiriladi).
  const alias = await readAlias(phone, cfg);
  const aliasHash = alias && alias.key ? alias.key : '';

  if (aliasHash && aliasHash === dev.key) {
    // Alias shu qurilmani ko'rsatadi, lekin binding bo'sh — o'z-o'zini tiklash (yangi qurilma emas).
    await forceDeviceBindingLink({
      device: dev, phone, verifiedMethod: 'alias_self_repair', fingerprint,
      event: { ...evBase, action: 'alias_self_repair' },
    });
    return trustedDevicePayload(phone);
  }

  if (aliasHash) {
    // Raqam BOSHQA qurilmaga bog'langan.
    let aliasBinding = null;
    try {
      aliasBinding = await aliasBindingData(alias);
    } catch (_) {}

    // Bir xil o'rnatma (OS yangilanishi hash'ni siljitgan) — yangi qurilma emas. Imtiyozlilarga yo'q.
    if (!privileged && aliasBinding
        && deviceSecurity.sameInstall(aliasBinding.fingerprint, fingerprint)) {
      await forceDeviceBindingLink({
        device: dev, phone, verifiedMethod: 'same_install_drift', fingerprint,
        event: { ...evBase, action: 'same_install_drift' },
      });
      return trustedDevicePayload(phone, { sameInstall: true });
    }

    // O'sha telefon, ilova qayta o'rnatilgan (FID yangi, androidId + brand/model/device/product
    // bir xil) — ega 2026-11-28: so'rovsiz va admin ko'rigisiz bog'lanadi, ADMIN raqamlari ham;
    // 24 s pul chiqimi bloki YO'Q. «Йўқ» bloki (shu qurilmadan) amal qiladi.
    if (aliasBinding && deviceSecurity.sameDeviceReinstall(aliasBinding.fingerprint, fingerprint)) {
      const devDenial = await deviceSec.sameDeviceDenial(phone, fingerprint);
      if (devDenial.blocked) {
        await deviceSec.logEvent({
          ...evBase, action: 'attempt_denied_device', result: 'blocked_24h', prevHash: aliasHash,
          note: deviceSecurity.RESOLUTION_REINSTALL,
        });
        return {
          status: 'blocked',
          reason: 'owner_rejected',
          retryAfterMs: Math.max(0, devDenial.untilMs - Date.now()),
          selfServeHint: 'owner_rejected',
          code: 'DEVICE_DENIED_24H',
          messages: deviceSecurity.messagesFor('DEVICE_DENIED_24H'),
          message: 'Bu qurilmadan kirish hisob egasi tomonidan rad etildi.',
        };
      }
      await forceDeviceBindingLink({
        device: dev, phone, verifiedMethod: deviceSecurity.RESOLUTION_REINSTALL, fingerprint,
        event: {
          ...evBase,
          action: deviceSecurity.RESOLUTION_REINSTALL,
          result: 'linked',
          note: privileged ? 'privileged_phone' : '',
        },
      });
      let resolved = [];
      try {
        resolved = await deviceSec.resolveRequestsOnReinstall({ phone, hash: dev.key, fingerprint });
      } catch (e) {
        console.error(JSON.stringify({ action: 'reinstall_resolve_requests_failed', err: String(e && e.message) }));
      }
      await deviceSec.notifyAccount(phone, 'reinstalled', { label },
        { dataType: 'device_reinstalled' });
      console.log(JSON.stringify({
        action: deviceSecurity.RESOLUTION_REINSTALL, result: 'linked', phoneTail: phone.slice(-4),
        privileged, resolvedRequests: resolved.length,
      }));
      return trustedDevicePayload(phone, { sameDeviceReinstall: true });
    }

    // Эга 2026-12-04 («Қурилма тасдиқлари» → «Авто», «Фақат ўша модель»): эски APK билан боғланган
    // (сақланганда `ssaid` йўқ) рақам шу моделдаги янги ўрнатмадан — режим `auto` бўлса ўзи тасдиқланади.
    // Имтиёзли рақам — ҳеч қачон; эгаси «Йўқ» деган фаол блок бўлса — қўлда. Режим фақат шу ҳолатда ўқилади.
    if (!privileged && aliasBinding
        && deviceSecurity.sameModelLegacyRebind(aliasBinding.fingerprint, fingerprint)
        && (await deviceSec.approvalMode()) === 'auto'
        && !(await deviceSec.hasActiveDenial(phone))) {
      const method = deviceSecurity.RESOLUTION_SAME_MODEL;
      await forceDeviceBindingLink({
        device: dev, phone, verifiedMethod: method, fingerprint,
        event: { ...evBase, action: method, result: 'linked', prevHash: aliasHash },
      });
      let resolved = [];
      try {
        resolved = await deviceSec.resolveRequestsOnReinstall({ phone, hash: dev.key, fingerprint, resolution: method });
      } catch (e) {
        console.error(JSON.stringify({ action: 'same_model_resolve_requests_failed', err: String(e && e.message) }));
      }
      await deviceSec.notifyAccount(phone, 'reinstalled', { label },
        { dataType: 'device_reinstalled' });
      console.log(JSON.stringify({
        action: method, result: 'linked', phoneTail: phone.slice(-4), resolvedRequests: resolved.length,
      }));
      return trustedDevicePayload(phone, { sameDeviceReinstall: true });
    }

    // Эга 2026-12-15: режим `auto` — бошқа модел ҳам ўзи тасдиқланади ([autoApproveAnyDevice]).
    // Эга 2026-12-20 («А», хавф тушунтирилди): админ (панел роли) рақамлари ҳам — эски телефон/админ кўриги йўқ.
    if (!deviceSecurity.isWebFingerprint(fingerprint)
        && (await deviceSec.approvalMode()) === 'auto'
        && !(await deviceSec.hasActiveDenial(phone))) {
      return autoApproveAnyDevice({ phone, dev, fingerprint, evBase, label, prevHash: aliasHash });
    }

    if (autoHonored) {
      await forceDeviceBindingLink({
        device: dev, phone, verifiedMethod: 'admin_auto', fingerprint,
        event: { ...evBase, action: 'emergency_auto_approved' },
      });
      await deviceSec.markTrustLimited(phone, 'emergency_auto_approve');
      return trustedDevicePayload(phone, { autoApproved: true });
    }

    const oldDeviceLabel = aliasBinding ? oldDeviceLabelFromBinding(aliasBinding) : '';
    await deviceSec.logEvent({
      ...evBase, action: 'attempt_new_device', result: 'approval_required', prevHash: aliasHash,
    });
    await deviceSec.notifyAttempt({ phone, label, city });
    return {
      status: 'phone_bound_other_device',
      selfServeAvailable: true,
      adminReviewAvailable: true,
      oldDeviceLabel,
      message:
        'Bu raqam boshqa qurilmaga bog\'liq. Eski qurilmadan tasdiqlashingiz mumkin.',
    };
  }

  // Raqamda faol bog'lanish yo'q. Hisob bo'lsa (ilgari kirilgan / admin raqami) — begona
  // qurilma uni «birinchi bog'lash» bilan egallay olmaydi: faqat admin ko'rigi.
  if (privileged || await deviceSec.accountExists(phone)) {
    // Эга 2026-12-15: режим `auto` — боғланиши йўқ мавжуд ҳисоб ҳам ўзи тасдиқланади (веб/«Йўқ» — қўлда).
    // Эга 2026-12-20 («А»): имтиёзли (админ) рақамлар ҳам.
    if (!deviceSecurity.isWebFingerprint(fingerprint)
        && (await deviceSec.approvalMode()) === 'auto'
        && !(await deviceSec.hasActiveDenial(phone))) {
      return autoApproveAnyDevice({ phone, dev, fingerprint, evBase, label, prevHash: '' });
    }
    if (autoHonored) {
      await forceDeviceBindingLink({
        device: dev, phone, verifiedMethod: 'admin_auto', fingerprint,
        event: { ...evBase, action: 'emergency_auto_approved' },
      });
      await deviceSec.markTrustLimited(phone, 'emergency_auto_approve');
      return trustedDevicePayload(phone, { autoApproved: true });
    }
    await deviceSec.logEvent({
      ...evBase, action: 'attempt_unbound_account', result: 'admin_review_required',
    });
    return {
      status: 'phone_bound_other_device',
      reason: 'account_unbound',
      selfServeAvailable: false,
      adminReviewAvailable: true,
      oldDeviceLabel: '',
      message: 'Bu raqam uchun administrator tasdig\'i kerak.',
    };
  }

  // Yangi raqam + yangi qurilma: birinchi bog'lash (ro'yxatdan o'tish).
  try {
    await forceDeviceBindingLink({
      device: dev,
      phone,
      verifiedMethod: 'fingerprint_first_bind',
      fingerprint,
      // Ega 2026-12-06: birinchi bog'lash raqam egaligini ISBOTLAMAYDI — hisob Telegram tasdig'igacha
      // tasdiqlanmagan (`users.phoneVerified` yo'q). Darvoza yoqilsa bonus/pul yechish/hamkorlik — tasdiq bilan.
      event: { ...evBase, action: 'first_bind', note: 'phone_unverified' },
    });
  } catch (linkErr) {
    console.error('checkDeviceBinding first bind failed:', linkErr.message || linkErr);
    // Pending-code fallback олиб ташланди — клиент қайта уринишни кўрсатади.
    return {
      status: 'needs_verification',
      skipSms: true,
      message: 'Qurilmani bog\'lab bo\'lmadi. Qayta urinib ko\'ring.',
    };
  }

  // `phoneVerified: false` — qo'shimcha maydon (eski klient e'tiborsiz qoldiradi).
  return trustedDevicePayload(phone, { firstBind: true, phoneVerified: false });
});

/**
 * Device bindingдан кейин Auth session (createUser + claims + customToken).
 * UI checkDeviceBindingдан кейин очилиши мумкин — бу CF фонда чақирилади.
 */
exports.createPhoneSession = authFunctions
  .runWith({ timeoutSeconds: 60, memory: '256MB', minInstances: 1 })
  .https.onCall(async (data, context) => {
  if (data && data.warmup === true) {
    return { ok: true };
  }

  const phone = canonicalUid(data.phone || '');
  const hash = String(data.deviceFingerprintHash || '').trim().toLowerCase();

  if (phone.length < 12) {
    throw new functions.https.HttpsError('invalid-argument', 'Telefon raqami noto\'g\'ri');
  }
  if (!isValidFingerprintHash(hash)) {
    throw new functions.https.HttpsError('invalid-argument', 'deviceFingerprintHash noto\'g\'ri');
  }

  const cfg = await deviceSecCfg.get();
  await deviceSecCfg.checkAppCheck(context, 'createPhoneSession', cfg);
  // Xom hash → kalit (eski hujjat — o'tish davrida), 2026-12-06.
  const bindingSnap = (await resolveDevice(hash, cfg)).snap;
  if (!bindingSnap.exists) {
    throw new functions.https.HttpsError(
      'failed-precondition',
      'Qurilma hali bog\'lanmagan. Qayta urinib ko\'ring.',
    );
  }

  const binding = bindingSnap.data() || {};
  if (deviceBindingBlocked(binding)) {
    throw new functions.https.HttpsError(
      'permission-denied',
      'Qurilma vaqtincha cheklangan. Birozdan keyin qayta urinib ko\'ring.',
    );
  }

  const boundPhone = canonicalUid(binding.phone || '');
  if (boundPhone !== phone) {
    throw new functions.https.HttpsError(
      'permission-denied',
      'Qurilma va telefon mos emas.',
    );
  }
  // 12-01 gacha brauzerga bog'lanib qolgan raqamlar: brauzer raqam bilan token olmaydi (faqat QR).
  if (deviceSecurity.isWebFingerprint(binding.fingerprint)
      || deviceSecurity.isWebFingerprint(deviceSecurity.cleanFingerprint(data.fingerprint))) {
    throw deviceSecurity.secError(functions, 'permission-denied', 'WEB_QR_ONLY');
  }

  try {
    const customToken = await createPhoneCustomToken(phone);
    return {
      status: 'ok',
      customToken,
    };
  } catch (authErr) {
    console.error('createPhoneSession failed:', authErr.message || authErr);
    throw new functions.https.HttpsError(
      'internal',
      'Kirish tokeni yaratilmadi. Qayta urinib ko\'ring.',
    );
  }
});

/**
 * Faza 1 self-serve: yangi qurilma eski qurilmadan tasdiq so‘raydi
 * (`phone_bound_other_device`). Auth yo‘q — hali session ochilmagan.
 */
exports.requestDeviceTransfer = authFunctions
  .runWith({ timeoutSeconds: 60, memory: '256MB' })
  .https.onCall(async (data, context) => {
  const phone = canonicalUid(data.phone || '');
  const rawToHash = String(data.deviceFingerprintHash || '').trim().toLowerCase();
  const fingerprint = deviceSecurity.cleanFingerprint(data.fingerprint);

  if (phone.length < 12) {
    throw new functions.https.HttpsError('invalid-argument', 'Telefon raqami noto\'g\'ri');
  }
  if (!isValidFingerprintHash(rawToHash)) {
    throw new functions.https.HttpsError('invalid-argument', 'deviceFingerprintHash noto\'g\'ri');
  }
  if (deviceSecurity.isWebFingerprint(fingerprint)) {
    throw deviceSecurity.secError(functions, 'failed-precondition', 'WEB_QR_ONLY');
  }
  const cfg = await deviceSecCfg.get();
  await deviceSecCfg.checkAppCheck(context, 'requestDeviceTransfer', cfg);
  // 2026-12-06: so'rovga xom hash EMAS, kalitlar yoziladi (`keyVersion: 2`). `resolveDevice` — yangi
  // qurilmaning eski (xom ID'li) yozuvi bo'lsa shu yerda kalitga ko'chadi (tasdiqda kalit bilan topiladi).
  const toHash = (await resolveDevice(rawToHash, cfg)).key;

  const alias = await readAlias(phone, cfg);
  if (!alias) {
    throw new functions.https.HttpsError(
      'failed-precondition',
      'Bu raqam hali bog‘lanmagan. Oddiy kirishni urinib ko‘ring.',
      { code: 'PHONE_NOT_BOUND', messages: deviceSecurity.messagesFor('PHONE_NOT_BOUND') },
    );
  }
  const fromHash = alias.key;
  if (!fromHash) {
    throw new functions.https.HttpsError(
      'failed-precondition',
      'Eski qurilma yozuvi yaroqsiz. Adminga murojaat qiling.',
      { code: 'PHONE_NOT_BOUND', messages: deviceSecurity.messagesFor('PHONE_NOT_BOUND') },
    );
  }
  if (fromHash === toHash) {
    return { status: 'already_bound', message: 'Qurilma allaqachon bog‘langan.' };
  }
  // «Йўқ» дан кейин 24 соат шу қурилма шу рақамга сўров юбора олмайди (ега 2026-11-28).
  const denial = await deviceSec.getDenialAny(phone, [toHash, cfg.legacyRawKeysAccepted ? rawToHash : '']);
  if (denial.blocked) {
    throw deviceSecurity.secError(functions, 'failed-precondition', 'DEVICE_DENIED_24H',
      { untilMs: denial.untilMs });
  }
  const ipKey = deviceSecurity.ipKeyOf(context);
  const approxCity = deviceSecurity.approxCityOf(context);
  const platform = deviceSecurity.platformOf(fingerprint);

  const dayAgo = admin.firestore.Timestamp.fromDate(
    new Date(Date.now() - 24 * 60 * 60 * 1000),
  );
  const recentSnap = await db.collection('device_transfer_requests')
    .where('phone', '==', phone)
    .where('createdAt', '>=', dayAgo)
    .limit(20)
    .get();
  if (recentSnap.size >= DEVICE_TRANSFER_MAX_PER_DAY) {
    throw new functions.https.HttpsError(
      'resource-exhausted',
      'Bugungi qurilma almashtirish limiti tugadi. Keyinroq urinib ko‘ring.',
    );
  }

  // Bir xil juftlik uchun mavjud pending ni qayta ishlatamiz.
  // Eski so'rovlarda hash'lar xom bo'lishi mumkin — kalitga keltirib solishtiriladi.
  const keyOfStored = (x, field) => {
    const r = deviceKeys.refFromStored(x[field], x.keyVersion);
    return r ? r.key : '';
  };
  const existingPending = recentSnap.docs.find((d) => {
    const x = d.data() || {};
    return x.status === 'pending'
      && (x.channel || 'old_device_push') === 'old_device_push'
      && keyOfStored(x, 'toHash') === toHash
      && keyOfStored(x, 'fromHash') === fromHash;
  });
  if (existingPending) {
    const ex = existingPending.data() || {};
    const exp = ex.expiresAt && typeof ex.expiresAt.toDate === 'function'
      ? ex.expiresAt.toDate().getTime()
      : 0;
    if (exp > Date.now()) {
      return {
        status: 'pending',
        requestId: existingPending.id,
        expiresAtMs: exp,
        oldDeviceLabel: String(ex.oldDeviceLabel || ''),
      };
    }
    await existingPending.ref.set({
      status: 'expired',
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
  }

  // Boshqa pending so‘rovlarni bekor qilish (bitta faol). Admin ko‘rigi so‘rovi tegilmaydi.
  const batch = db.batch();
  for (const d of recentSnap.docs) {
    if (d.id === (existingPending && existingPending.id)) continue;
    if ((d.data() || {}).channel === 'admin_review') continue;
    if ((d.data() || {}).status === 'pending') {
      batch.set(d.ref, {
        status: 'cancelled',
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      }, { merge: true });
    }
  }

  let oldDeviceLabel = '';
  try {
    const oldBind = await aliasBindingData(alias);
    if (oldBind) oldDeviceLabel = oldDeviceLabelFromBinding(oldBind);
  } catch (_) {}

  const newDeviceLabel = deviceSecurity.deviceLabelOf(fingerprint);
  const reqRef = db.collection('device_transfer_requests').doc();
  const expiresAt = admin.firestore.Timestamp.fromDate(
    new Date(Date.now() + DEVICE_TRANSFER_TTL_MS),
  );
  batch.set(reqRef, {
    phone,
    fromHash,
    toHash,
    keyVersion: deviceKeys.KEY_VERSION,
    // Sirlar (FID/ssaid/hardwareId) himoyalangan — saqlangan iz bilan xom hash'ni tiklab bo'lmaydi.
    toFingerprint: deviceKeys.protectFingerprint(fingerprint),
    newDeviceLabel,
    oldDeviceLabel,
    platform,
    approxCity,
    ipKey,
    status: 'pending',
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    expiresAt,
    channel: 'old_device_push',
  });
  await batch.commit();
  await deviceSec.logEvent({
    phone, action: 'peer_requested', result: 'pending', hash: toHash, prevHash: fromHash,
    platform, label: newDeviceLabel, ipKey, city: approxCity, requestId: reqRef.id,
    channel: 'old_device_push', actor: 'new_device',
  });

  try {
    await notifyDeviceTransferRequest(phone, reqRef.id, newDeviceLabel, {
      platform, approxCity,
    });
  } catch (e) {
    console.error('requestDeviceTransfer notify:', e.message || e);
  }

  return {
    status: 'pending',
    requestId: reqRef.id,
    expiresAtMs: Date.now() + DEVICE_TRANSFER_TTL_MS,
    oldDeviceLabel,
  };
});

/** Yangi qurilma: transfer holatini poll qiladi (auth yo‘q). */
exports.getDeviceTransferStatus = authFunctions
  .runWith({ timeoutSeconds: 30, memory: '256MB' })
  .https.onCall(async (data, context) => {
  const phone = canonicalUid(data.phone || '');
  const rawToHash = String(data.deviceFingerprintHash || '').trim().toLowerCase();
  const requestId = String(data.requestId || '').trim();

  if (phone.length < 12 || !isValidFingerprintHash(rawToHash) || !requestId) {
    throw new functions.https.HttpsError('invalid-argument', 'Parametrlar noto\'g\'ri');
  }
  await deviceSecCfg.checkAppCheck(context, 'getDeviceTransferStatus');

  const snap = await db.collection('device_transfer_requests').doc(requestId).get();
  if (!snap.exists) {
    throw new functions.https.HttpsError('not-found', 'So‘rov topilmadi');
  }
  const req = snap.data() || {};
  // So'rovdagi `toHash` — kalit (yangi) yoki xom (eski); kalit bilan solishtiriladi.
  const reqTo = deviceKeys.refFromStored(req.toHash, req.keyVersion);
  if (canonicalUid(req.phone || '') !== phone || !reqTo || reqTo.key !== deviceKeys.bindingKeyOf(rawToHash)) {
    throw new functions.https.HttpsError('permission-denied', 'So‘rov mos emas');
  }

  let status = String(req.status || 'pending');
  const exp = req.expiresAt && typeof req.expiresAt.toDate === 'function'
    ? req.expiresAt.toDate().getTime()
    : 0;
  if (status === 'pending' && exp > 0 && exp <= Date.now()) {
    await snap.ref.set({
      status: 'expired',
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
    status = 'expired';
  }

  return {
    // `approving` — tasdiq bajarilmoqda (bir necha soniya); eski klientlar uchun `pending`.
    status: status === 'approving' ? 'pending' : status,
    requestId,
    channel: String(req.channel || 'old_device_push'),
    expiresAtMs: exp || null,
    oldDeviceLabel: String(req.oldDeviceLabel || ''),
  };
});

/**
 * Chaqiruvchi — raqam HOZIR bog'langan qurilmami (alias hash) yoki uning o'sha o'rnatmasi
 * (OS yangilanishi hash'ni siljitgan; yangi klient `fingerprint` yuboradi). Eski klient faqat hash.
 */
async function boundDeviceMatch(phone, callerHash, callerFp) {
  // `callerHash` — klient XOM hash'i; alias bilan KALIT orqali solishtiriladi (2026-12-06).
  // `boundHash` — kalit (faqat prefiksi log/auditga yoziladi).
  const alias = await readAlias(phone);
  const boundHash = alias && alias.key ? alias.key : '';
  if (!boundHash || !isValidFingerprintHash(callerHash)) return { ok: false, boundHash };
  if (boundHash === deviceKeys.bindingKeyOf(callerHash)) return { ok: true, boundHash, drift: false };
  if (!callerFp || !Object.keys(callerFp).length) return { ok: false, boundHash };
  const b = await aliasBindingData(alias);
  if (b && deviceSecurity.sameInstall(b.fingerprint, callerFp)) {
    return { ok: true, boundHash, drift: true };
  }
  return { ok: false, boundHash };
}

/**
 * Bog'langan qurilma (auth + joriy alias qurilmasi): «Бу сизми?» → Ҳа / Йўқ (ega 2026-11-28).
 * Ҳа → bog'lanish ko'chadi + 24 s pul chiqimi yopiq. Йўқ → shu qurilma 24 s blok, hisobning barcha
 * refresh token'lari bekor (bog'langan qurilma o'z bog'lanishi bilan jim qayta kiradi), audit,
 * adminlarga xabar. Ikkala kanal ham (peer va admin_review) — egasi admin ko'rigini ham rad eta oladi.
 */
exports.respondDeviceTransfer = authFunctions
  .runWith({ timeoutSeconds: 60, memory: '256MB' })
  .https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Authentication required');
  }
  const tokenPhone = canonicalUid(callerPhone(context));
  const requestId = String(data.requestId || '').trim();
  const approve = data.approve === true;
  const callerHash = String(data.deviceFingerprintHash || '').trim().toLowerCase();
  const callerFp = deviceSecurity.cleanFingerprint(data.fingerprint);

  if (!requestId || !isValidFingerprintHash(callerHash)) {
    throw new functions.https.HttpsError('invalid-argument', 'Parametrlar noto\'g\'ri');
  }

  const ref = db.collection('device_transfer_requests').doc(requestId);
  const snap = await ref.get();
  if (!snap.exists) {
    throw new functions.https.HttpsError('not-found', 'So‘rov topilmadi');
  }
  const req = snap.data() || {};
  const phone = canonicalUid(req.phone || '');
  if (!phone || phone !== tokenPhone) {
    throw new functions.https.HttpsError('permission-denied', 'Bu so‘rov sizniki emas');
  }
  const match = await boundDeviceMatch(phone, callerHash, callerFp);
  if (!match.ok) {
    throw new functions.https.HttpsError(
      'permission-denied',
      'Faqat eski (joriy) qurilmadan tasdiqlash mumkin.',
      { code: 'DEVICE_NOT_BOUND', messages: deviceSecurity.messagesFor('DEVICE_NOT_BOUND') },
    );
  }
  // Yangi qurilma havolasi: yangi so'rovda kalit, eskisida xom (kalitga keltiriladi; eski hujjat ko'chadi).
  const cfg = await deviceSecCfg.get();
  const toDev = deviceKeys.refFromStored(req.toHash, req.keyVersion, { legacyAccepted: cfg.legacyRawKeysAccepted });
  if (!toDev) {
    throw new functions.https.HttpsError('failed-precondition', 'Yangi qurilma hash yaroqsiz');
  }
  const toHash = toDev.key;
  // 12-01 gacha yaratilgan brauzer so'rovi: «Ҳа» bilan brauzer asosiy bo'lmaydi («Йўқ» — mumkin).
  if (approve && (deviceSecurity.isWebFingerprint(req.toFingerprint) || String(req.platform || '') === 'web')) {
    throw deviceSecurity.secError(functions, 'failed-precondition', 'WEB_QR_ONLY');
  }
  const channel = String(req.channel || 'old_device_push');

  // Bitta g'olib (§22): pending → approving | rejected tranzaksiyada.
  const claim = await db.runTransaction(async (tx) => {
    const s = await tx.get(ref);
    const r = s.data() || {};
    const st = String(r.status || '');
    const exp = r.expiresAt && typeof r.expiresAt.toMillis === 'function' ? r.expiresAt.toMillis() : 0;
    if (st === 'pending' && exp > 0 && exp <= Date.now()) {
      tx.set(ref, { status: 'expired', updatedAt: admin.firestore.FieldValue.serverTimestamp() }, { merge: true });
      return { ok: false, status: 'expired' };
    }
    if (st !== 'pending') return { ok: false, status: st === 'approving' ? 'pending' : st };
    tx.set(ref, {
      status: approve ? 'approving' : 'rejected',
      respondedAt: admin.firestore.FieldValue.serverTimestamp(),
      respondedBy: 'bound_device',
      approverHashPrefix: deviceSecurity.hashPrefix(deviceKeys.bindingKeyOf(callerHash)),
      approverSameInstall: match.drift === true,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
    return { ok: true };
  });
  if (!claim.ok) {
    return { status: claim.status, requestId };
  }

  if (!approve) {
    // Siljigan hash'li (o'sha o'rnatma) egasi: alias'ni joriy hash'ga tuzatamiz — aks holda
    // token bekor qilingach uning jim qayta kirishi ishonchli bo'lmay qolardi.
    if (match.drift) {
      await forceDeviceBindingLink({
        device: await resolveDevice(callerHash, cfg), phone, verifiedMethod: 'same_install_drift', fingerprint: callerFp,
        event: { action: 'drift_heal', actor: `peer:${phone}`, requestId },
      });
    }
    // Blok kalit bo'yicha (checkDeviceBinding / requestDeviceTransfer kalit bilan qidiradi).
    const untilMs = await deviceSec.setDenial({
      phone, hash: toHash, reason: 'owner_rejected', requestId,
    });
    const revoked = await deviceSec.revokeAccountSessions(phone);
    await deviceSec.logEvent({
      phone, action: 'peer_rejected', result: 'denied_24h', hash: toHash, requestId, channel,
      actor: `peer:${phone}`, label: req.newDeviceLabel, platform: req.platform, revoked,
    });
    await deviceSec.alertAdmins({
      title: '⚠️ Қурилма рад этилди',
      body: `…${phone.slice(-4)}: эгаси «Йўқ» деди (${req.newDeviceLabel || 'янги қурилма'}). `
        + 'Қурилма 24 соат блок, сессиялар бекор.',
      extraData: { kind: 'device_peer_rejected', requestId },
    });
    console.log(JSON.stringify({ action: 'peer_rejected', requestId, phoneTail: phone.slice(-4), revoked }));
    return {
      status: 'rejected',
      requestId,
      deniedUntilMs: untilMs,
      sessionsRevoked: revoked,
      reauthRequired: revoked,
    };
  }

  try {
    await forceDeviceBindingLink({
      device: toDev,
      phone,
      verifiedMethod: 'peer_device_transfer',
      fingerprint: deviceSecurity.cleanFingerprint(req.toFingerprint),
      event: {
        action: 'peer_approved', actor: `peer:${phone}`, requestId, channel,
        label: req.newDeviceLabel, platform: req.platform, city: req.approxCity,
      },
    });
  } catch (e) {
    await ref.set({ status: 'pending', updatedAt: admin.firestore.FieldValue.serverTimestamp() }, { merge: true });
    console.error(JSON.stringify({ action: 'peer_approve_failed', requestId, err: String(e && e.message) }));
    throw new functions.https.HttpsError('internal', 'DEVICE_APPROVE_FAILED');
  }
  const limitedUntilMs = await deviceSec.markTrustLimited(phone, 'peer_device_transfer');
  await ref.set({
    status: 'approved',
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    limitedUntil: limitedUntilMs ? admin.firestore.Timestamp.fromMillis(limitedUntilMs) : null,
  }, { merge: true });

  return {
    status: 'approved',
    requestId,
    limitedUntilMs,
  };
});

/** Bog'langan qurilma: o'ziga kelgan pending so'rovlar (peer + admin ko'rigi). */
exports.listMyPendingDeviceTransfers = authFunctions
  // 7 кунда энг кўп чақирилган фойдаланувчи callable'и (159) — 512 MB (эга 2026-12-15, 3-тўлқин A3).
  .runWith(fnCaps.hotCallable({ timeoutSeconds: 30 }))
  .https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Authentication required');
  }
  const phone = canonicalUid(callerPhone(context));
  const callerHash = String(data.deviceFingerprintHash || '').trim().toLowerCase();
  if (phone.length < 12 || !isValidFingerprintHash(callerHash)) {
    throw new functions.https.HttpsError('invalid-argument', 'Parametrlar noto\'g\'ri');
  }
  const match = await boundDeviceMatch(phone, callerHash, deviceSecurity.cleanFingerprint(data.fingerprint));
  if (!match.ok) return { items: [] };

  const snap = await db.collection('device_transfer_requests')
    .where('phone', '==', phone)
    .where('status', '==', 'pending')
    .limit(10)
    .get();

  const now = Date.now();
  const items = [];
  for (const d of snap.docs) {
    const x = d.data() || {};
    const exp = x.expiresAt && typeof x.expiresAt.toDate === 'function'
      ? x.expiresAt.toDate().getTime()
      : 0;
    if (exp > 0 && exp <= now) {
      await d.ref.set({
        status: 'expired',
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      }, { merge: true });
      continue;
    }
    items.push({
      requestId: d.id,
      newDeviceLabel: String(x.newDeviceLabel || ''),
      platform: String(x.platform || ''),
      approxCity: String(x.approxCity || ''),
      channel: String(x.channel || 'old_device_push'),
      expiresAtMs: exp || null,
      createdAtMs: x.createdAt && typeof x.createdAt.toDate === 'function'
        ? x.createdAt.toDate().getTime()
        : null,
    });
  }
  return { items };
});

/** SMS yoki admin kodi tasdiqlangandan keyin qurilmani bog'lash. */
// 30 с / 256 MB — жонлидаги қиймат (аввал умумий builder'дан мерос эди; эга 2026-12-04 тузатиши фақат minInstances'ни ўзгартирсин).
exports.registerDeviceBinding = authFunctions.runWith({ timeoutSeconds: 30, memory: '256MB' }).https.onCall(async (data, context) => {
  const phone = canonicalUid(data.phone || '');
  const hash = String(data.deviceFingerprintHash || '').trim().toLowerCase();
  const verifiedMethod = String(data.verifiedMethod || 'sms');
  const fingerprint = data.fingerprint && typeof data.fingerprint === 'object'
    ? data.fingerprint
    : {};

  if (phone.length < 12) {
    throw new functions.https.HttpsError('invalid-argument', 'Telefon raqami noto\'g\'ri');
  }
  if (!isValidFingerprintHash(hash)) {
    throw new functions.https.HttpsError('invalid-argument', 'deviceFingerprintHash noto\'g\'ri');
  }
  if (!['sms', 'admin_code'].includes(verifiedMethod)) {
    throw new functions.https.HttpsError('invalid-argument', 'verifiedMethod noto\'g\'ri');
  }
  if (deviceSecurity.isWebFingerprint(fingerprint)) {
    throw deviceSecurity.secError(functions, 'failed-precondition', 'WEB_QR_ONLY');
  }

  if (verifiedMethod === 'admin_code') {
    const code = String(data.adminCode || '').trim();
    const settingsSnap = await db.collection('settings').doc('app').get();
    const expected = String((settingsSnap.data() || {}).deviceAdminCode || '').trim();
    if (!expected || code !== expected) {
      throw new functions.https.HttpsError('permission-denied', 'Admin kodi noto\'g\'ri');
    }
  } else {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Authentication required');
    }
    const tokenPhone = callerPhone(context);
    if (canonicalUid(tokenPhone) !== phone) {
      throw new functions.https.HttpsError('permission-denied', 'Telefon token mos emas');
    }
  }

  const cfg = await deviceSecCfg.get();
  await deviceSecCfg.checkAppCheck(context, 'registerDeviceBinding', cfg);
  // Xom hash → kalit (2026-12-06): yozuv kalit ID'ga, eski hujjat ko'chadi, alias — kalit.
  const dev = await resolveDevice(hash, cfg);
  const aliasRef = db.collection('device_aliases').doc(phone);
  const storedFp = deviceKeys.protectFingerprint(deviceSecurity.cleanFingerprint(fingerprint));

  await db.runTransaction(async (tx) => {
    const st = await readBindingInTx(tx, dev);
    const aliasSnap = await tx.get(aliasRef);

    if (aliasSnap.exists) {
      const a = aliasSnap.data() || {};
      const aliasRefStored = deviceKeys.refFromStored(a.deviceFingerprintHash, a.keyVersion);
      if (aliasRefStored && aliasRefStored.key !== dev.key) {
        throw new functions.https.HttpsError(
          'failed-precondition',
          'Bu raqam boshqa qurilmaga bog\'liq',
        );
      }
    }

    if (st.exists) {
      const boundPhone = canonicalUid(st.data.phone || '');
      if (boundPhone && boundPhone !== phone) {
        throw new functions.https.HttpsError(
          'failed-precondition',
          'Bu qurilma boshqa raqamga bog\'liq',
        );
      }
    }

    const now = admin.firestore.FieldValue.serverTimestamp();
    writeBindingInTx(tx, st, {
      phone,
      firstRegisteredAt: st.exists ? (st.data.firstRegisteredAt || now) : now,
      lastSeenAt: now,
      failedAttempts: 0,
      isBlocked: false,
      blockedUntil: admin.firestore.FieldValue.delete(),
      verifiedMethod,
      fingerprint: storedFp,
      updatedAt: now,
    });

    tx.set(aliasRef, {
      phone,
      deviceFingerprintHash: dev.key,
      keyVersion: deviceKeys.KEY_VERSION,
      updatedAt: now,
    }, { merge: true });
  });

  return { ok: true, deviceFingerprintHash: hash };
});

/**
 * ESKI «admin kodi» (pending_codes) oqimi — YOPILDI (ega 2026-11-28). Klient 2026-10 dan beri
 * chaqirmaydi, lekin funksiyalar jonli edi: `autoApprovePendingCode` kodni o'zi tasdiqlar,
 * `getPendingCodeStatus` kodni auth'siz qaytarar, `verifyPendingCodeAndRegister` token berardi —
 * ya'ni raqamni bilgan har kim kira olardi. Eksportlar qoladi (deploy o'chirishni so'ramasin),
 * hammasi `ENDPOINT_RETIRED` bilan rad etadi; triggerlar hech narsa yozmaydi.
 */
function retiredAuthEndpoint(name) {
  // 30 с / 256 MB — жонлидаги қиймат (аввал мерос; энди minInstances сукут 0 — ёпилган endpoint уйғоқ турмайди).
  return authFunctions.runWith({ timeoutSeconds: 30, memory: '256MB' }).https.onCall(async () => {
    console.warn(JSON.stringify({ action: 'retired_endpoint_called', name }));
    throw deviceSecurity.secError(functions, 'unimplemented', 'ENDPOINT_RETIRED');
  });
}

exports.requestPendingCode = retiredAuthEndpoint('requestPendingCode');
exports.getPendingCodeStatus = retiredAuthEndpoint('getPendingCodeStatus');
exports.verifyPendingCodeAndRegister = retiredAuthEndpoint('verifyPendingCodeAndRegister');

exports.autoApprovePendingCode = functions.runWith(fnCaps.trigger()).firestore
  .document('pending_codes/{phone}')
  .onCreate(async () => {
    console.warn(JSON.stringify({ action: 'retired_trigger', name: 'autoApprovePendingCode' }));
    return null;
  });

exports.autoApprovePendingCodeOnUpdate = functions.runWith(fnCaps.trigger()).firestore
  .document('pending_codes/{phone}')
  .onUpdate(async () => {
    console.warn(JSON.stringify({ action: 'retired_trigger', name: 'autoApprovePendingCodeOnUpdate' }));
    return null;
  });

exports.changeDevicePhone = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Auth required');
  }

  const deviceFingerprintHash = String(data.deviceFingerprintHash || '')
    .trim()
    .toLowerCase();
  const newPhone = canonicalUid(data.newPhone || '');

  if (!isValidFingerprintHash(deviceFingerprintHash)) {
    throw new functions.https.HttpsError(
      'invalid-argument',
      'Bad fingerprint hash',
    );
  }
  if (newPhone.length < 12) {
    throw new functions.https.HttpsError('invalid-argument', 'Telefon noto\'g\'ri');
  }

  // Ҳисобни эгаллаш тешиги ёпилди (админ аудити, 2026-10-08). Аввал фақат
  // `context.auth` текширилар эди (аноним сессия ҳам ўтарди): ҳар ким ЎЗ
  // қурилмасининг боғланишини БЕГОНА рақамга кўчириб, `device_aliases`ни
  // устидан ёзар, кейин `checkDeviceBinding` → `createPhoneSession` ўша
  // рақамга token берарди. Энди: (1) фақат телефон token'и бор чақирувчи,
  // (2) фақат ЎЗ қурилмаси (боғланишдаги рақам = token рақами), (3) янги
  // рақам бошқа қурилмага боғланмаган ва унда мавжуд ҳисоб (`users`) йўқ.
  const tokenPhone = canonicalUid(callerPhone(context));
  if (!tokenPhone || tokenPhone.length < 12) {
    throw new functions.https.HttpsError('permission-denied', 'Phone login required');
  }

  // Xom hash → kalit (2026-12-06); eski hujjat o'tish davrida taniladi va tranzaksiyada ko'chadi.
  const dev = await resolveDevice(deviceFingerprintHash);
  const bindingSnap = dev.snap;

  if (!bindingSnap.exists) {
    throw new functions.https.HttpsError('not-found', 'Device binding not found');
  }

  const oldPhone = canonicalUid(bindingSnap.data().phone || '');
  if (!oldPhone || oldPhone.length < 12) {
    throw new functions.https.HttpsError(
      'failed-precondition',
      'Binding has no phone',
    );
  }
  if (oldPhone !== tokenPhone) {
    throw new functions.https.HttpsError('permission-denied', 'DEVICE_NOT_YOURS');
  }
  if (deviceSecurity.isWebFingerprint(bindingSnap.data().fingerprint)) {
    throw deviceSecurity.secError(functions, 'failed-precondition', 'WEB_QR_ONLY');
  }
  if (newPhone === oldPhone) {
    return { ok: true, unchanged: true };
  }

  const userQuery = await db.collection('users')
    .where('phone', '==', oldPhone)
    .limit(1)
    .get();

  const newAliasRef = db.collection('device_aliases').doc(newPhone);
  const newUser12Ref = db.collection('users').doc(newPhone);
  const newUser9Ref = db.collection('users').doc(newPhone.slice(3));

  await db.runTransaction(async (t) => {
    const st = await readBindingInTx(t, dev);
    const [aliasSnap, u12, u9] = await Promise.all([
      t.get(newAliasRef), t.get(newUser12Ref), t.get(newUser9Ref),
    ]);
    const a = aliasSnap.exists ? (aliasSnap.data() || {}) : {};
    const aliasStored = aliasSnap.exists ? deviceKeys.refFromStored(a.deviceFingerprintHash, a.keyVersion) : null;
    if (String(a.deviceFingerprintHash || '') && (!aliasStored || aliasStored.key !== dev.key)) {
      throw new functions.https.HttpsError('failed-precondition', 'PHONE_BOUND_OTHER_DEVICE');
    }
    if (u12.exists || u9.exists) {
      throw new functions.https.HttpsError('failed-precondition', 'PHONE_HAS_ACCOUNT');
    }
    if (!st.exists) {
      throw new functions.https.HttpsError('not-found', 'Device binding not found');
    }
    writeBindingInTx(t, st, {
      phone: newPhone,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });

    t.delete(db.collection('device_aliases').doc(oldPhone));
    t.set(db.collection('device_aliases').doc(newPhone), {
      phone: newPhone,
      deviceFingerprintHash: dev.key,
      keyVersion: deviceKeys.KEY_VERSION,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });

    if (!userQuery.empty) {
      t.update(userQuery.docs[0].ref, {
        phone: newPhone,
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
    }
  });

  return { ok: true, message: 'Phone updated successfully' };
});

/**
 * Admin: global avtomatik tasdiqlash sozlamasi. Ega 2026-11-28: SERVER UNI E'TIBORSIZ QOLDIRADI
 * (`isDeviceBindingAutoApproveEnabled`) — qiymat saqlanadi va auditga yoziladi, xolos.
 */
exports.adminSetDeviceBindingAutoApprove = functions.https.onCall(async (data, context) => {
  const actor = await assertAdmin(String(data.adminPhone || ''), context);
  const enabled = data.enabled === true;
  await db.collection('settings').doc('app').set({
    deviceBindingAutoApprove: enabled,
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  }, { merge: true });
  await db.collection('admin_audit').add({
    kind: 'device_auto_approve_setting', actor, enabled,
    serverIgnored: deviceSecurity.DEVICE_SEC.EMERGENCY_HONOR_AUTO_APPROVE !== true,
    at: admin.firestore.FieldValue.serverTimestamp(),
  });
  return {
    ok: true,
    enabled,
    serverIgnored: deviceSecurity.DEVICE_SEC.EMERGENCY_HONOR_AUTO_APPROVE !== true,
  };
});

/**
 * Admin «Қурилмалар» amallari (ega 2026-12-06): faqat admin/superadmin (`DEVICE_SEC.DECIDER_ROLES`,
 * «Қурилма тасдиқлари» bilan bir xil) — dispetcher endi qurilma bog'lay olmaydi. `deviceFingerprintHash`
 * (yoki `ref`) — `adminListDeviceBindings` qaytargan bog'lanish KALITI (hujjat ID'si), xom hash emas.
 */
async function assertDeviceAdmin(data, context) {
  const actor = await assertAdmin(String(data.adminPhone || ''), context);
  const role = String(await deviceSec.roleOf(actor)).toLowerCase();
  if (!deviceSecurity.DEVICE_SEC.DECIDER_ROLES.includes(role)) {
    throw new functions.https.HttpsError('permission-denied', 'Admin only');
  }
  const ref = String(data.ref || data.deviceFingerprintHash || '').trim().toLowerCase();
  if (!isValidFingerprintHash(ref)) {
    throw new functions.https.HttpsError('invalid-argument', 'deviceFingerprintHash noto\'g\'ri');
  }
  return { actor, hash: ref };
}

/** Admin: bir bosishda avtomatik tasdiqlash (konfliktlarni hal qiladi). */
exports.adminAutoApproveDeviceBinding = functions.https.onCall(async (data, context) => {
  const { actor, hash } = await assertDeviceAdmin(data, context);
  let phone = canonicalUid(data.phone || '');
  if (phone.length < 12) {
    const bindingSnap = await db.collection('device_bindings').doc(hash).get();
    phone = canonicalUid((bindingSnap.data() || {}).phone || '');
  }
  if (phone.length < 12) {
    throw new functions.https.HttpsError('invalid-argument', 'Telefon raqami topilmadi');
  }
  await adminApproveDeviceLink({ actor, hash, phone, method: 'admin_auto' });
  return { ok: true, phone, deviceFingerprintHash: hash };
});

/**
 * Admin qo'lda bog'lash (ega 2026-11-28): imtiyozli raqam — faqat superadmin; audit
 * (`admin_audit` + `device_binding_events`); yangi qurilma → 24 s pul chiqimi yopiq.
 */
async function adminApproveDeviceLink({ actor, hash, phone, method }) {
  await deviceSec.assertCanApproveFor({ callerUid: actor, targetPhone: phone });
  const prevAlias = await readAlias(phone);
  const prevHash = prevAlias && prevAlias.key ? prevAlias.key : '';
  await forceDeviceBindingLink({
    device: { key: hash, docId: hash },
    phone,
    verifiedMethod: method,
    event: { action: method, actor: `admin:${actor}` },
  });
  if (prevHash !== hash) {
    await deviceSec.markTrustLimited(phone, method);
  }
  await db.collection('admin_audit').add({
    kind: 'device_binding_admin_link', method, actor, target: phone,
    hashPrefix: deviceSecurity.hashPrefix(hash),
    at: admin.firestore.FieldValue.serverTimestamp(),
  });
}

/** Admin: qo'lda tasdiqlash (telefonni admin kiritadi). */
exports.adminManualApproveDeviceBinding = functions.https.onCall(async (data, context) => {
  const { actor, hash } = await assertDeviceAdmin(data, context);
  const phone = canonicalUid(data.phone || '');
  if (phone.length < 12) {
    throw new functions.https.HttpsError('invalid-argument', 'Telefon raqami noto\'g\'ri');
  }
  await adminApproveDeviceLink({ actor, hash, phone, method: 'admin_manual' });
  return { ok: true, phone, deviceFingerprintHash: hash };
});

/** Admin: blokni ochish. */
exports.adminUnblockDeviceBinding = functions.https.onCall(async (data, context) => {
  const { actor, hash } = await assertDeviceAdmin(data, context);
  const ref = db.collection('device_bindings').doc(hash);
  // Mavjud bo'lmagan ID uchun bo'sh hujjat yaratilmasin (avval `set merge` yaratib yuborardi).
  if (!(await ref.get()).exists) {
    throw new functions.https.HttpsError('not-found', 'Binding topilmadi');
  }
  await db.collection('admin_audit').add({
    kind: 'device_binding_admin_unblock', actor, hashPrefix: deviceSecurity.hashPrefix(hash),
    at: admin.firestore.FieldValue.serverTimestamp(),
  });
  await ref.set({
    isBlocked: false,
    failedAttempts: 0,
    blockedUntil: admin.firestore.FieldValue.delete(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  }, { merge: true });
  return { ok: true };
});

/** Admin: binding rad etish / o'chirish. */
exports.adminRejectDeviceBinding = functions.https.onCall(async (data, context) => {
  const { hash } = await assertDeviceAdmin(data, context);
  const bindingRef = db.collection('device_bindings').doc(hash);
  const bindingSnap = await bindingRef.get();
  if (!bindingSnap.exists) {
    throw new functions.https.HttpsError('not-found', 'Binding topilmadi');
  }
  const phone = canonicalUid(bindingSnap.data().phone || '');
  const batch = db.batch();
  batch.delete(bindingRef);
  if (phone.length >= 12) {
    batch.delete(db.collection('device_aliases').doc(phone));
  }
  await batch.commit();
  await deviceSec.logEvent({
    phone, action: 'admin_binding_deleted', hash, actor: `admin:${digits(context.auth.token.phone_number || '')}`,
  });
  return { ok: true };
});

/**
 * Bir martalik: eski `device_bindings` (ID hash emas) → `device_bindings_legacy`.
 * `dryRun: true` — faqat hisob, yozmaydi.
 */
exports.migrateOldBindings = functions.https.onCall(async (data, context) => {
  await assertAdmin(String(data.adminPhone || ''), context);
  const dryRun = data.dryRun === true;
  const now = admin.firestore.FieldValue.serverTimestamp();

  const bindingsSnap = await db.collection('device_bindings').get();
  const legacyBindings = bindingsSnap.docs.filter((doc) => !isValidFingerprintHash(doc.id));

  const aliasesSnap = await db.collection('device_aliases').get();
  const staleAliases = aliasesSnap.docs.filter((doc) => {
    const h = String((doc.data() || {}).deviceFingerprintHash || '').toLowerCase();
    return h.length > 0 && !isValidFingerprintHash(h);
  });

  if (dryRun) {
    return {
      ok: true,
      dryRun: true,
      legacyBindingsCount: legacyBindings.length,
      staleAliasesCount: staleAliases.length,
      legacyBindingIds: legacyBindings.slice(0, 20).map((d) => d.id),
    };
  }

  let bindingsMoved = 0;
  let aliasesRemoved = 0;
  const BATCH_LIMIT = 400;

  for (let i = 0; i < legacyBindings.length; i += BATCH_LIMIT) {
    const chunk = legacyBindings.slice(i, i + BATCH_LIMIT);
    const batch = db.batch();
    for (const doc of chunk) {
      const legacyRef = db.collection('device_bindings_legacy').doc(doc.id);
      batch.set(legacyRef, {
        ...doc.data(),
        legacyDocId: doc.id,
        migratedAt: now,
        migratedBy: digits(data.adminPhone || ''),
      });
      batch.delete(doc.ref);
      bindingsMoved += 1;
    }
    await batch.commit();
  }

  for (let i = 0; i < staleAliases.length; i += BATCH_LIMIT) {
    const chunk = staleAliases.slice(i, i + BATCH_LIMIT);
    const batch = db.batch();
    for (const doc of chunk) {
      const legacyRef = db.collection('device_bindings_legacy').doc(`alias_${doc.id}`);
      batch.set(legacyRef, {
        type: 'stale_device_alias',
        phone: doc.id,
        ...doc.data(),
        migratedAt: now,
        migratedBy: digits(data.adminPhone || ''),
      });
      batch.delete(doc.ref);
      aliasesRemoved += 1;
    }
    await batch.commit();
  }

  return {
    ok: true,
    dryRun: false,
    bindingsMoved,
    aliasesRemoved,
  };
});

// «Эски телефоним йўқ» → admin ko'rigi + admin panel «Қурилма тасдиқлари» (ega 2026-11-28).
deviceSecurity.attachDeviceSecurity(exports, {
  functions,
  authFunctions,
  db,
  admin,
  canonicalUid,
  requireCallerRoles,
  isValidFingerprintHash,
  forceDeviceBindingLink,
  oldDeviceLabelFromBinding,
  callerPhone,
  sec: deviceSec,
  // 2026-12-06: xom hash → kalit, alias o'qish, App Check (device_binding_keys.js, device_security_config.js).
  resolveDevice,
  readAlias,
  aliasBindingData,
  deviceSecCfg,
});

// Kompyuterda QR orqali kirish (WhatsApp Web uslubi; ega 2026-11-28, 10-band). Bosqich
// `server_config/qr_web_login` — hujjat yo'q = OFF. Telefon bog'lanishiga tegmaydi.
require('./qr_web_login').attachQrWebLogin(exports, {
  functions,
  authFunctions,
  db,
  admin,
  canonicalUid,
  callerPhone,
  isValidFingerprintHash,
  boundDeviceMatch,
  createPhoneCustomToken,
  notifyUserInApp,
  deviceSecurity,
  sec: deviceSec,
});

// Kirish xatolari — bitta umumiy xabar: qaysi raqam admin ekanini, PIN
// berilganmi yoki yo'qmi — tashqaridan ajratib bo'lmasin.
const ADMIN_SIGNIN_DENIED =
  'Телефон ёки PIN нотўғри. PIN олиш учун superadmin\'га мурожаат қилинг.';

/**
 * Admin web: telefon + SHAXSIY PIN (ega qarori 2026-10-08, admin audit D-1).
 * Avval faqat telefon yetarli edi (SMS/parolsiz) — admin raqamini bilgan
 * har kim panelga kirardi. PIN: `admin_pin.js` (`admin_credentials/{docId}`,
 * scrypt, 5 xato → 15 daqiqa qulf). Panel roli: admin, superadmin,
 * dispatcher, finance, auditor.
 */
exports.adminWebSignIn = functions.https.onCall(async (data) => {
  const phone = canonicalUid(data.phone || '');
  const pin = String((data && data.pin) || '').trim();
  if (!phone || phone.length < 9) {
    throw new functions.https.HttpsError(
      'invalid-argument',
      'Telefon raqami noto\'g\'ri',
    );
  }
  if (!/^\d{6,12}$/.test(pin)) {
    throw new functions.https.HttpsError('invalid-argument', 'ADMIN_PIN_REQUIRED');
  }
  const found = await findUserDocByPhone(phone);
  const role = found
    ? String((found.snap.data() || {}).role || 'user').trim().toLowerCase()
    : '';
  if (!found || !adminPin.PANEL_ROLES.includes(role)) {
    throw new functions.https.HttpsError('permission-denied', ADMIN_SIGNIN_DENIED);
  }
  const check = await adminPin.checkAdminPin(db, { docId: found.docId, pin });
  if (!check.ok) {
    console.warn(JSON.stringify({
      action: 'adminWebSignIn', result: 'denied', errorCode: check.code,
      userId: found.docId,
    }));
    if (check.code === 'ADMIN_PIN_LOCKED') {
      throw new functions.https.HttpsError(
          'resource-exhausted',
          'Кўп марта нотўғри PIN киритилди. 15 дақиқадан кейин қайта уриниб кўринг.',
          { code: 'ADMIN_PIN_LOCKED' });
    }
    throw new functions.https.HttpsError('permission-denied', ADMIN_SIGNIN_DENIED);
  }
  const e164 = `+${phone}`;
  let authUser;
  try {
    authUser = await admin.auth().getUserByPhoneNumber(e164);
  } catch (e) {
    if (e.code === 'auth/user-not-found') {
      authUser = await admin.auth().createUser({ phoneNumber: e164 });
    } else {
      throw e;
    }
  }
  // phone_number'ni DOIMIY custom claim sifatida saqlaymiz — shunda ID token
  // 1 soatdan keyin yangilanganda ham claim yo'qolmaydi (Firestore qoidalari
  // isAdmin() shu claimga tayanadi).
  await admin.auth().setCustomUserClaims(authUser.uid, {
    ...(authUser.customClaims || {}),
    phone_number: e164,
  });
  const token = await admin.auth().createCustomToken(authUser.uid, {
    phone_number: e164,
  });
  return {
    token,
    uid: found.docId,
    phone: e164,
    role,
    mustChangePin: check.mustChange === true,
  };
});

/**
 * Superadmin: panel roli bor foydalanuvchiga yangi PIN berish (yoki
 * unutilganini tiklash — qulf ham ochiladi). PIN tasodifiy, javobda BIR
 * MARTA qaytadi (serverda faqat xesh). Audit — `admin_audit`.
 */
exports.adminSetAdminPin = functions.https.onCall(async (data, context) => {
  const actorUid = await requireCallerRoles(context, ['superadmin'], 'Faqat superadmin');
  const target = canonicalUid((data && data.targetPhone) || '');
  if (!target || target.length < 9) {
    throw new functions.https.HttpsError('invalid-argument', 'targetPhone');
  }
  const found = await findUserDocByPhone(target);
  const role = found
    ? String((found.snap.data() || {}).role || 'user').trim().toLowerCase()
    : '';
  if (!found || !adminPin.PANEL_ROLES.includes(role)) {
    throw new functions.https.HttpsError(
        'failed-precondition', 'ADMIN_PIN_TARGET_NOT_PANEL_ROLE');
  }
  const pin = adminPin.generatePin();
  await adminPin.storeAdminPin(db, { docId: found.docId, pin, setBy: actorUid });
  await db.collection('admin_audit').add({
    kind: 'admin_pin_set', actor: actorUid, target: found.docId, role,
    at: admin.firestore.FieldValue.serverTimestamp(),
  });
  return { ok: true, pin, target: found.docId };
});

/** Admin: o'z PIN'ini almashtirish (joriy PIN bilan; xatolar sanaladi). */
exports.adminChangeOwnPin = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Login required');
  }
  const tokenPhone = callerPhone(context);
  const found = tokenPhone ? await findUserDocByPhone(tokenPhone) : null;
  const role = found
    ? String((found.snap.data() || {}).role || 'user').trim().toLowerCase()
    : '';
  if (!found || !adminPin.PANEL_ROLES.includes(role)) {
    throw new functions.https.HttpsError('permission-denied', 'Admin only');
  }
  const currentPin = String((data && data.currentPin) || '').trim();
  const newPin = String((data && data.newPin) || '').trim();
  const weak = adminPin.validateNewPin(newPin);
  if (weak) {
    throw new functions.https.HttpsError('invalid-argument', weak);
  }
  if (newPin === currentPin) {
    throw new functions.https.HttpsError('invalid-argument', 'ADMIN_PIN_SAME');
  }
  const check = await adminPin.checkAdminPin(db, { docId: found.docId, pin: currentPin });
  if (!check.ok) {
    throw new functions.https.HttpsError(
        check.code === 'ADMIN_PIN_LOCKED' ? 'resource-exhausted' : 'permission-denied',
        check.code);
  }
  await adminPin.storeAdminPin(db, { docId: found.docId, pin: newPin, setBy: found.docId });
  await db.collection('admin_audit').add({
    kind: 'admin_pin_changed_self', actor: found.docId,
    at: admin.firestore.FieldValue.serverTimestamp(),
  });
  return { ok: true };
});

/** Буюртма status patch — `OrdersRepository._statusPatch` билан синхрон. */
function buildOrderStatusPatch(status) {
  const s = String(status || '').trim();
  const data = {
    status: s,
    statusUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
  };
  const fulfillmentMap = {
    new: 'pending',
    accepted: 'confirmed',
    ready: 'confirmed',
    rejected: 'cancelled',
    in_delivery: 'courier_picked',
    delivered: 'completed',
  };
  if (fulfillmentMap[s]) {
    data.fulfillmentStatus = fulfillmentMap[s];
  }
  if (s === 'in_delivery') {
    data.inDeliveryAt = admin.firestore.FieldValue.serverTimestamp();
    data.fulfillmentStatus = 'courier_picked';
  }
  if (s === 'delivered') {
    data.deliveredAt = admin.firestore.FieldValue.serverTimestamp();
    data.fulfillmentStatus = 'completed';
    data.paymentStatus = 'paid';
  }
  if (s === 'rejected') {
    data.rejectedAt = admin.firestore.FieldValue.serverTimestamp();
    data.fulfillmentStatus = 'cancelled';
  }
  if (s === 'accepted' || s === 'ready') {
    data.fulfillmentStatus = 'confirmed';
    if (s === 'accepted') {
      data.confirmedAt = admin.firestore.FieldValue.serverTimestamp();
    }
  }
  if (s === 'new') {
    data.fulfillmentStatus = 'pending';
  }
  return data;
}

const ADMIN_JOB_AD_STATUSES = new Set([
  'pending', 'active', 'completed', 'blocked',
]);

function isJobsBoardAdDataJs(d) {
  const t = String((d && d.type) || '');
  if (t === 'cheap_product') return false;
  return ['work', 'service', 'ad', 'announcement'].includes(t) || t === '';
}

function urgentForJobAdType(type, isUrgent) {
  if (!isUrgent) return false;
  const t = String(type || '');
  return t === 'work' || t === 'ad';
}

function jobAdExpiryDays(type, isUrgent) {
  const t = String(type || '');
  const urgent = urgentForJobAdType(t, isUrgent === true);
  if (urgent) return 2;
  if (t === 'work') return 3;
  if (t === 'service') return 30;
  if (t === 'ad') return 14;
  return 14;
}

async function getJobsBoardAdOrThrow(adId) {
  const ref = db.collection('ads').doc(adId);
  const snap = await ref.get();
  if (!snap.exists) {
    throw new functions.https.HttpsError('not-found', 'Ad not found');
  }
  if (!isJobsBoardAdDataJs(snap.data())) {
    throw new functions.https.HttpsError(
      'failed-precondition', 'Not a jobs board ad');
  }
  return { ref, snap };
}

const JOBS_DAILY_AD_LIMIT = 10;
const JOBS_DAILY_COMPLAINT_LIMIT = 20;

const TASHKENT_UTC_OFFSET_MS = 5 * 60 * 60 * 1000; // Toshkent: UTC+5, DST yo'q

/**
 * Toshkent kunining boshi (UTC `Date`). Kunlik limit "kuni" mijoz va serverning
 * vaqt zonasiga bog'liq bo'lmasin (Functions UTC'da ishlaydi: avval limit
 * Toshkent vaqti bilan 05:00 da yangilanardi).
 */
function tashkentDayStart(now = new Date()) {
  const shifted = now.getTime() + TASHKENT_UTC_OFFSET_MS;
  return new Date(shifted - (shifted % 86400000) - TASHKENT_UTC_OFFSET_MS);
}

const JOB_AD_REQUEST_ID_RE = /^[A-Za-z0-9_-]{8,64}$/;

/** Bir xil (uid, requestId) → har doim bir xil hujjat id (qayta yuborish idempotent). */
function jobAdIdFor(uid, requestId) {
  const h = crypto.createHash('sha256').update(`${uid}:${requestId}`).digest('hex');
  return `jad_${h.slice(0, 28)}`;
}

/**
 * Egasining PROFILIDAN olingan jamoat ma'lumoti: ism va ommaviy hudud yorlig'i
 * ("Гурлан тумани, Хоразм вилояти"). Mijoz yuborgan `authorName`/`address`ga
 * ishonilmaydi (CLAUDE.md 18) va uy manzili ommaviy e'longa tushmaydi (40).
 */
async function ownerPublicStamp(uid, geo) {
  const d = digits(uid);
  const ids = new Set([d]);
  if (d.length === 12 && d.startsWith('998')) ids.add(d.slice(3));
  if (d.length === 9) ids.add(`998${d}`);
  let name = '';
  for (const id of ids) {
    try {
      const snap = await db.collection('users').doc(id).get();
      if (!snap.exists) continue;
      const u = snap.data() || {};
      name = String(u.name || u.fullName || u.displayName || '').trim().slice(0, 80);
      if (name) break;
    } catch (e) {
      console.error('ownerPublicStamp', e.message || e);
    }
  }
  let area = '';
  try {
    const pick = (s) => {
      const v = s && s.exists ? (s.data() || {}) : {};
      // `nameUz` — кирилл, `name` — лотин (geo_* ҳужжатлари; `geoNameFor`).
      // Эски иловалар учун ёрлиқ кирилл бўлади.
      return String(v.nameUz || v.name || '').trim();
    };
    const [dSnap, rSnap] = await Promise.all([
      geo && geo.districtId
        ? db.collection('geo_districts').doc(geo.districtId).get() : null,
      geo && geo.regionId
        ? db.collection('geo_regions').doc(geo.regionId).get() : null,
    ]);
    area = [pick(dSnap), pick(rSnap)].filter(Boolean).join(', ');
  } catch (e) {
    console.error('ownerPublicStamp area', e.message || e);
  }
  return { name, area };
}

/**
 * Вакансия иш берувчиси (эга 2026-11-28): ЧАҚИРУВЧИНИКИ ва блокланмаган бўлса `{ name, isFactory }`, акс ҳолда
 * `null`. business — `businesses/{id}.ownerId`; restaurant — `restaurants/{id}.ownerUid`; shop — фақат ўз
 * `tv_shops/{uid}` (id = чақирувчи телефони). Клиент юборган номга ишонилмайди (18-банд).
 */
async function resolveVacancyEmployer(uid, kind, id) {
  try {
    if (kind === 'business') {
      const s = await db.collection('businesses').doc(id).get();
      const b = s.exists ? (s.data() || {}) : null;
      if (!b || canonicalUid(String(b.ownerId || '')) !== uid || b.status === 'blocked') return null;
      return { name: String(b.name || '').trim().slice(0, 80), isFactory: b.category === 'manufacturing' };
    }
    if (kind === 'restaurant') {
      const s = await db.collection('restaurants').doc(id).get();
      const r = s.exists ? (s.data() || {}) : null;
      if (!r || canonicalUid(String(r.ownerUid || '')) !== uid) return null;
      return { name: String(r.name || '').trim().slice(0, 80), isFactory: false };
    }
    if (kind === 'shop') {
      if (canonicalUid(id) !== uid) return null;
      const s = await db.collection('tv_shops').doc(id).get();
      const x = s.exists ? (s.data() || {}) : null;
      if (!x || x.status === 'blocked') return null;
      return { name: String(x.name || '').trim().slice(0, 80), isFactory: false };
    }
  } catch (e) {
    console.error('resolveVacancyEmployer', e.message || e);
  }
  return null;
}

/** Mijoz: Иш топ эълон (CF-only, auth + телефон + кунлик лимит + idempotency). */
exports.submitJobAd =functions.https.onCall(async (data, context) => {
  const started = Date.now();
  const clientRequestId = String((data && data.requestId) || '').trim();
  const idempotent = JOB_AD_REQUEST_ID_RE.test(clientRequestId);
  const requestId = idempotent ? clientRequestId : crypto.randomUUID();
  let logUser = '';
  const log = (result, extra = {}) => console.log(JSON.stringify({
    module: 'jobs', action: 'submitJobAd', result, requestId,
    userId: logUser, durationMs: Date.now() - started, ...extra,
  }));
  const fail = (code, message, errorCode, extra = {}) => {
    log('error', { errorCode, ...extra });
    return new functions.https.HttpsError(code, message, { code: errorCode });
  };

  if (!context.auth) {
    throw fail('unauthenticated', 'Authentication required', 'UNAUTHENTICATED');
  }
  const uid = canonicalUid(callerPhone(context));
  if (!uid || uid.length < 9) {
    throw fail('permission-denied', 'Phone mismatch', 'PHONE_MISMATCH');
  }
  // Telefon logga CHIQMAYDI — qisqa hash.
  logUser = crypto.createHash('sha256').update(uid).digest('hex').slice(0, 12);

  const type = String((data && data.type) || '').trim();
  if (!['work', 'service', 'ad'].includes(type)) {
    throw fail('invalid-argument', 'Invalid type', 'JOB_AD_INVALID_TYPE');
  }
  // «Вакансиялар» (эга 2026-11-28): `work` = ФАҚАТ иш берувчининг тузилмали вакансияси (`vacancy` шарт).
  // Сарлавҳа = лавозим; матн бўш бўлса — «Талаблар»; `priceText` — эски иловалар учун маош ёрлиғи.
  let vac = null;
  if (type === 'work') {
    vac = jobVacancy.normalizeVacancy(data && data.vacancy,
      (code) => fail('invalid-argument', code, code, { type }));
  }
  const rawText = String((data && data.text) || '').trim();
  const text = vac && rawText.length < 3 ? vac.vacancy.requirements : rawText;
  if (text.length < 3 || text.length > 2000) {
    throw fail('invalid-argument', 'text 3..2000', 'JOB_AD_TEXT_LENGTH', { type });
  }
  const title = vac ? vac.vacancy.position : String((data && data.title) || '').trim().slice(0, 120);
  if (title.length < 3 || title.length > 120) {
    throw fail('invalid-argument', 'title 3..120', 'JOB_AD_TITLE_LENGTH', { type });
  }
  const priceText = vac
    ? jobVacancy.salaryText(vac.vacancy)
    : String((data && data.priceText) || '').trim().slice(0, 80);
  // Вакансия «шошилинч» бўлмайди (2 кунлик муддат 30 кунликни қисқартирмасин).
  const isUrgent = vac ? false : urgentForJobAdType(type, data && data.isUrgent === true);

  // Idempotency: shu `requestId` bilan e'lon allaqachon yaratilgan bo'lsa —
  // YANGISI yaratilmaydi va limitga ham hisoblanmaydi (tarmoq qayta urinishi).
  const adRef = idempotent
    ? db.collection('ads').doc(jobAdIdFor(uid, clientRequestId)) : null;
  if (adRef) {
    const existing = await adRef.get();
    if (existing.exists) {
      const ex = existing.data() || {};
      log('duplicate', { adId: adRef.id, type });
      return { ok: true, adId: adRef.id, status: String(ex.status || 'pending'), duplicate: true };
    }
  }

  // MEDIUM-4: admin «Ҳудудлар ва хизматлар» — `jobs` модули ёпиқ бўлса ЯНГИ эълон йўқ
  // (дубликат юқорида аввалги натижани олади; таҳрир/ўчириш бу ерга келмайди).
  const gate = await moduleGate.moduleOpenFor(db, 'jobs', uid, { activeDistrictId: data && data.geoDistrictId });
  if (!gate.open) {
    throw fail('failed-precondition', moduleGate.MODULE_CLOSED, moduleGate.MODULE_CLOSED,
      { type, moduleStatus: gate.status });
  }

  const dayStart = tashkentDayStart();
  // Янги ёзувлар canonical; эски 9-рақамли ҳам санаш.
  const phoneVariants = [...new Set([
    uid,
    uid.length >= 12 && uid.startsWith('998') ? uid.slice(3) : '',
  ].filter((p) => p.length >= 9))];

  let todayCount = 0;
  for (const phoneKey of phoneVariants) {
    const recentSnap = await db.collection('ads')
      .where('authorPhone', '==', phoneKey)
      .where('createdAt', '>=', admin.firestore.Timestamp.fromDate(dayStart))
      .limit(40)
      .get();
    for (const doc of recentSnap.docs) {
      const t = String((doc.data() || {}).type || '');
      if (['work', 'service', 'ad'].includes(t)) {
        todayCount += 1;
      }
    }
    if (todayCount >= JOBS_DAILY_AD_LIMIT) break;
  }
  if (todayCount >= JOBS_DAILY_AD_LIMIT) {
    throw fail('resource-exhausted', 'Daily ad limit reached',
      'JOB_AD_DAILY_LIMIT', { type, todayCount });
  }

  const days = vac ? jobVacancy.VACANCY_EXPIRY_DAYS : jobAdExpiryDays(type, isUrgent);
  const expiresAt = admin.firestore.Timestamp.fromDate(
    new Date(Date.now() + days * 24 * 60 * 60 * 1000),
  );

  // Вакансия: иш берувчи (ихтиёрий) — ЧАҚИРУВЧИНИКИ бўлиши шарт, номи серверда олинади (18-банд);
  // туман (ихтиёрий) — мавжуд `geo_districts` бўлса шу ҳудуд, бўлмаса профил ҳудуди.
  let vacancyDoc = null;
  let vacancyGeo = null;
  if (vac) {
    vacancyDoc = { ...vac.vacancy };
    const v = vac.vacancy;
    if (v.employerKind) {
      const emp = await resolveVacancyEmployer(uid, v.employerKind, v.employerId);
      if (!emp) {
        throw fail('invalid-argument', 'VACANCY_EMPLOYER_INVALID', 'VACANCY_EMPLOYER_INVALID', { type });
      }
      vacancyDoc.employerName = emp.name;
      vacancyDoc.employerKey = jobVacancy.employerKeyOf(v.employerKind, v.employerId);
      if (emp.isFactory) vacancyDoc.isFactory = true;
    }
    if (vac.districtId) {
      const ds = await db.collection('geo_districts').doc(vac.districtId).get();
      const dd = ds.exists ? (ds.data() || {}) : null;
      if (!dd) {
        throw fail('invalid-argument', 'VACANCY_DISTRICT_INVALID', 'VACANCY_DISTRICT_INVALID', { type });
      }
      const regionId = String(dd.regionId || '').trim();
      vacancyGeo = regionId ? { districtId: vac.districtId, regionId } : { districtId: vac.districtId };
    }
  }

  const autoApprove = await isJobsAutoApproveEnabled();
  const status = autoApprove ? 'active' : 'pending';
  const geo = vacancyGeo || await ownerGeoStamp(uid);
  const pub = await ownerPublicStamp(uid, geo);

  const doc = {
    type,
    text,
    title,
    ...(priceText ? { priceText } : {}),
    authorName: pub.name || 'Фойдаланувчи',
    authorPhone: uid,
    // Faqat ommaviy hudud yorlig'i (uy manzili emas): eski ilova versiyalari
    // `address`ni ko'rsatadi, yangisi `districtId`dan tilli nom oladi.
    address: pub.area,
    // Hudud serverda aniqlanadi (qarang: ownerGeoStamp).
    ...geo,
    isUrgent,
    ...(vacancyDoc ? { vacancy: vacancyDoc } : {}),
    status,
    expiresAt,
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    editedAt: null,
    ...(autoApprove
      ? {
          moderatedAt: admin.firestore.FieldValue.serverTimestamp(),
          moderatedBy: 'auto',
          autoApproved: true,
        }
      : {}),
  };

  let adId;
  if (adRef) {
    try {
      await adRef.create(doc);
      adId = adRef.id;
    } catch (e) {
      // Ikki parallel chaqiruv: bittasi yaratdi, ikkinchisi shuni qaytaradi.
      if (e && (e.code === 6 || /ALREADY_EXISTS/i.test(String(e.message || '')))) {
        const ex = (await adRef.get()).data() || {};
        log('duplicate', { adId: adRef.id, type, race: true });
        return { ok: true, adId: adRef.id, status: String(ex.status || status), duplicate: true };
      }
      throw e;
    }
  } else {
    adId = (await db.collection('ads').add(doc)).id;
  }
  log('ok', { adId, type, status, idempotent });
  return { ok: true, adId, status };
});

/** Mijoz: Иш топ шикоят (CF-only, auth). */
exports.submitJobComplaint = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Authentication required');
  }
  const uid = canonicalUid(callerPhone(context));
  if (!uid || uid.length < 9) {
    throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
  }
  const adId = String((data && data.adId) || '').trim();
  const reason = String((data && data.reason) || '').trim();
  if (!adId) {
    throw new functions.https.HttpsError('invalid-argument', 'adId required');
  }
  if (reason.length < 3 || reason.length > 300) {
    throw new functions.https.HttpsError('invalid-argument', 'reason 3..300');
  }

  const { snap } = await getJobsBoardAdOrThrow(adId);
  const ad = snap.data() || {};
  const owner = canonicalUid(String(ad.authorPhone || ''));
  if (owner && owner === uid) {
    throw new functions.https.HttpsError(
      'failed-precondition', 'Cannot report own ad');
  }

  const dayStart = tashkentDayStart();
  const todaySnap = await db.collection('complaints')
    .where('reporterPhone', '==', uid)
    .where('createdAt', '>=', admin.firestore.Timestamp.fromDate(dayStart))
    .limit(JOBS_DAILY_COMPLAINT_LIMIT + 1)
    .get();
  if (todaySnap.size >= JOBS_DAILY_COMPLAINT_LIMIT) {
    throw new functions.https.HttpsError(
      'resource-exhausted', 'Daily complaint limit reached');
  }

  const openSnap = await db.collection('complaints')
    .where('adId', '==', adId)
    .where('reporterPhone', '==', uid)
    .where('resolved', '==', false)
    .limit(1)
    .get();
  if (!openSnap.empty) {
    return { ok: true, complaintId: openSnap.docs[0].id, duplicate: true };
  }

  const ref = await db.collection('complaints').add({
    adId,
    reason,
    reporterPhone: uid,
    resolved: false,
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  return { ok: true, complaintId: ref.id };
});

/** Admin web: Иш топ e'lonini o'chirish (Firestore rules custom token bilan ishlamaydi). */
exports.adminDeleteJobAd = functions.https.onCall(async (data, context) => {
  await assertAdmin(String(data.adminPhone || ''), context);
  const adId = String(data.adId || '').trim();
  if (!adId) {
    throw new functions.https.HttpsError('invalid-argument', 'adId required');
  }
  const { ref } = await getJobsBoardAdOrThrow(adId);
  await ref.delete();
  return { ok: true, adId };
});

/** Admin web: Иш топ e'lon statusi. */
exports.adminUpdateJobAdStatus = functions.https.onCall(async (data, context) => {
  const adminDocId = await assertAdmin(String(data.adminPhone || ''), context);
  const adId = String(data.adId || '').trim();
  const status = String(data.status || '').trim();
  if (!adId) {
    throw new functions.https.HttpsError('invalid-argument', 'adId required');
  }
  if (!ADMIN_JOB_AD_STATUSES.has(status)) {
    throw new functions.https.HttpsError('invalid-argument', 'Invalid status');
  }
  const { ref, snap } = await getJobsBoardAdOrThrow(adId);
  const existing = snap.data() || {};
  const patch = {
    status,
    moderatedAt: admin.firestore.FieldValue.serverTimestamp(),
    editedAt: admin.firestore.FieldValue.serverTimestamp(),
    moderatedBy: await actorAlias.aliasOf(adminDocId), // S2 (эга 2026-12-15): оммавий эълонда тахаллус
  };
  // Муддати ўтган эълонни админ қайта очса (`pending`/`active`) — муддат
  // янгиланади (`createJobAd` билан бир хил қоида). Акс ҳолда
  // `expirePendingTrips` бир дақиқа ичида уни яна `completed` қиларди —
  // бозорда бу `onAdUpdate`да аллақачон тузатилган.
  if (status === 'pending' || status === 'active') {
    const exp = existing.expiresAt && typeof existing.expiresAt.toMillis === 'function'
      ? existing.expiresAt.toMillis()
      : null;
    if (exp !== null && exp <= Date.now()) {
      const days = jobAdExpiryDays(existing.type, existing.isUrgent === true);
      patch.expiresAt = admin.firestore.Timestamp.fromDate(
        new Date(Date.now() + days * 24 * 60 * 60 * 1000),
      );
    }
  }
  await ref.update(patch);
  return { ok: true, adId, status };
});

/** Admin web: Иш топ e'lonini to'liq tahrirlash. */
exports.adminUpdateJobAd = functions.https.onCall(async (data, context) => {
  const adminDocId = await assertAdmin(String(data.adminPhone || ''), context);
  const adId = String(data.adId || '').trim();
  if (!adId) {
    throw new functions.https.HttpsError('invalid-argument', 'adId required');
  }
  const { ref, snap } = await getJobsBoardAdOrThrow(adId);
  const existing = snap.data() || {};
  const text = String(data.text || '').trim();
  if (!text) {
    throw new functions.https.HttpsError('invalid-argument', 'text required');
  }
  const type = String(data.type || existing.type || 'ad');
  const patch = {
    text,
    type,
    isUrgent: urgentForJobAdType(type, data.isUrgent === true),
    title: String(data.title != null ? data.title : (existing.title || '')).trim(),
    priceText: String(
      data.priceText != null ? data.priceText : (existing.priceText || ''),
    ).trim(),
    address: String(
      data.address != null ? data.address : (existing.address || ''),
    ).trim(),
    adminNote: String(
      data.adminNote != null ? data.adminNote : (existing.adminNote || ''),
    ).trim(),
    editedAt: admin.firestore.FieldValue.serverTimestamp(),
    moderatedAt: admin.firestore.FieldValue.serverTimestamp(),
    moderatedBy: await actorAlias.aliasOf(adminDocId), // S2 (эга 2026-12-15)
  };
  const status = String(data.status || '').trim();
  if (status && ADMIN_JOB_AD_STATUSES.has(status)) {
    patch.status = status;
  }
  if (data.clearExpiresAt === true) {
    // «Муддатни олиб ташлаш» — аввал null юборилмас, CF ҳам фақат қиймат
    // бўлганда ёзарди: тугма ҳеч нарса қилмасди.
    patch.expiresAt = admin.firestore.FieldValue.delete();
  } else if (data.expiresAt) {
    const exp = new Date(data.expiresAt);
    if (!Number.isNaN(exp.getTime())) {
      patch.expiresAt = admin.firestore.Timestamp.fromDate(exp);
    }
  }
  await ref.update(patch);
  return { ok: true, adId };
});

const ADMIN_SELL_SUBMISSION_STATUSES = new Set(['pending', 'reviewed', 'archived']);

/** Mijoz: sell_submissions yaratish (CF-only, rate limit). */
exports.submitSellSubmission = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Authentication required');
  }
  const uid = canonicalUid(callerPhone(context));
  if (!uid || uid.length < 9) {
    throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
  }
  const itemsIn = Array.isArray(data.items) ? data.items : [];
  if (itemsIn.length < 1 || itemsIn.length > 20) {
    throw new functions.https.HttpsError('invalid-argument', 'items 1..20');
  }
  const userName = String(data.userName || '').trim().slice(0, 80);
  const pickupAddress = String(data.pickupAddress || '').trim().slice(0, 500);
  const pickupNote = String(data.pickupNote || '').trim().slice(0, 300);
  const pickupLat = data.pickupLat != null ? Number(data.pickupLat) : null;
  const pickupLng = data.pickupLng != null ? Number(data.pickupLng) : null;

  const dayStart = new Date();
  dayStart.setHours(0, 0, 0, 0);
  const recentSnap = await db.collection('sell_submissions')
    .where('userId', '==', uid)
    .where('createdAt', '>=', admin.firestore.Timestamp.fromDate(dayStart))
    .limit(500)
    .get();
  if (recentSnap.size >= 500) {
    throw new functions.https.HttpsError(
      'resource-exhausted', 'Daily submission limit reached');
  }

  const payload = {
    userId: uid,
    userPhone: uid,
    userName,
    items: itemsIn.slice(0, 20),
    status: 'pending',
    visibleToUserIds: [],
    adminNote: '',
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  };
  if (pickupAddress) payload.pickupAddress = pickupAddress;
  if (Number.isFinite(pickupLat)) payload.pickupLat = pickupLat;
  if (Number.isFinite(pickupLng)) payload.pickupLng = pickupLng;
  if (pickupNote) payload.pickupDetails = { note: pickupNote };
  if (data.pickupDetails && typeof data.pickupDetails === 'object') {
    payload.pickupDetails = data.pickupDetails;
  }

  const ref = await db.collection('sell_submissions').add(payload);
  return { ok: true, submissionId: ref.id };
});

/** Admin web: sell_submissions status / forward (CF-only writes). */
exports.adminUpdateSellSubmission = functions.https.onCall(async (data, context) => {
  const adminDocId = await assertAdmin(String(data.adminPhone || ''), context);
  const submissionId = String(data.submissionId || '').trim();
  if (!submissionId) {
    throw new functions.https.HttpsError('invalid-argument', 'submissionId required');
  }
  const ref = db.collection('sell_submissions').doc(submissionId);
  const snap = await ref.get();
  if (!snap.exists) {
    throw new functions.https.HttpsError('not-found', 'submission not found');
  }

  const action = String(data.action || 'setStatus').trim();
  if (action === 'setStatus') {
    const status = String(data.status || '').trim();
    if (!ADMIN_SELL_SUBMISSION_STATUSES.has(status)) {
      throw new functions.https.HttpsError('invalid-argument', 'Invalid status');
    }
    const patch = {
      status,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      moderatedBy: adminDocId,
      moderatedAt: admin.firestore.FieldValue.serverTimestamp(),
      lastAdminAction: 'setStatus',
    };
    if (data.adminNote != null) {
      patch.adminNote = String(data.adminNote).trim();
    }
    await ref.update(patch);
    return { ok: true, submissionId, status };
  }

  if (action === 'forward') {
    const audience = String(data.forwardAudience || '').trim();
    if (!['all', 'selected'].includes(audience)) {
      throw new functions.https.HttpsError('invalid-argument', 'Invalid audience');
    }
    const patch = {
      forwardAudience: audience,
      forwardedAt: admin.firestore.FieldValue.serverTimestamp(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      moderatedBy: adminDocId,
      moderatedAt: admin.firestore.FieldValue.serverTimestamp(),
      lastAdminAction: 'forward',
    };
    if (audience === 'selected') {
      const raw = Array.isArray(data.targetUserIds) ? data.targetUserIds : [];
      const normalized = [...new Set(raw.map((x) => canonicalUid(String(x || '')))
        .filter((p) => p.length >= 9))];
      if (normalized.length === 0) {
        throw new functions.https.HttpsError('invalid-argument', 'targetUserIds required');
      }
      patch.visibleToUserIds = normalized;
    }
    if (data.adminNote != null && String(data.adminNote).trim()) {
      patch.adminNote = String(data.adminNote).trim();
    }
    await ref.update(patch);
    return { ok: true, submissionId, forwardAudience: audience };
  }

  throw new functions.https.HttpsError('invalid-argument', 'Unknown action');
});

/** Mijoz: tanishuv profili bo'yicha shikoyat (CF-only yozuv). */
exports.submitDatingReport = functions.https.onCall(async (data, context) => {
  const reporterId = datingCallerUid(context);
  const targetId = String(data.targetId || '').trim();
  const reason = String(data.reason || '').trim();
  if (!targetId || targetId === reporterId) {
    throw new functions.https.HttpsError('invalid-argument', 'targetId required');
  }
  if (reason.length < 3) {
    throw new functions.https.HttpsError('invalid-argument', 'reason too short');
  }
  const targetSnap = await db.collection('dating_profiles').doc(targetId).get();
  if (!targetSnap.exists) {
    throw new functions.https.HttpsError('not-found', 'profile not found');
  }

  const dayStart = new Date();
  dayStart.setHours(0, 0, 0, 0);
  const todaySnap = await db.collection('reports')
    .where('type', '==', 'dating_profile')
    .where('reporterId', '==', reporterId)
    .where('createdAt', '>=', admin.firestore.Timestamp.fromDate(dayStart))
    .limit(10)
    .get();
  if (todaySnap.size >= 5) {
    throw new functions.https.HttpsError(
      'resource-exhausted', 'Daily report limit reached');
  }

  const openSnap = await db.collection('reports')
    .where('type', '==', 'dating_profile')
    .where('reporterId', '==', reporterId)
    .where('targetId', '==', targetId)
    .where('status', '==', 'open')
    .limit(1)
    .get();
  if (!openSnap.empty) {
    return { ok: true, reportId: openSnap.docs[0].id, duplicate: true };
  }

  const ref = db.collection('reports').doc();
  await ref.set({
    type: 'dating_profile',
    reporterId,
    targetId,
    reason,
    status: 'open',
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  return { ok: true, reportId: ref.id };
});

/** Admin web: dating report resolve. */
exports.adminResolveDatingReport = functions.https.onCall(async (data, context) => {
  const adminDocId = await assertAdmin(String(data.adminPhone || ''), context);
  const reportId = String(data.reportId || '').trim();
  if (!reportId) {
    throw new functions.https.HttpsError('invalid-argument', 'reportId required');
  }
  const ref = db.collection('reports').doc(reportId);
  const snap = await ref.get();
  if (!snap.exists) {
    throw new functions.https.HttpsError('not-found', 'report not found');
  }
  await ref.update({
    status: 'resolved',
    resolvedAt: admin.firestore.FieldValue.serverTimestamp(),
    resolvedBy: adminDocId,
  });
  return { ok: true, reportId };
});

/** Admin web: shikoyatni hal qilindi deb belgilash. */
exports.adminResolveJobComplaint = functions.https.onCall(async (data, context) => {
  const adminDocId = await assertAdmin(String(data.adminPhone || ''), context);
  const complaintId = String(data.complaintId || '').trim();
  if (!complaintId) {
    throw new functions.https.HttpsError(
      'invalid-argument', 'complaintId required');
  }
  const ref = db.collection('complaints').doc(complaintId);
  const snap = await ref.get();
  if (!snap.exists) {
    throw new functions.https.HttpsError('not-found', 'Complaint not found');
  }
  await ref.update({
    resolved: true,
    resolvedAt: admin.firestore.FieldValue.serverTimestamp(),
    resolvedBy: adminDocId,
  });
  return { ok: true, complaintId };
});

const ADMIN_MARKET_AD_STATUSES = new Set(['active', 'inactive']);

function isMarketAdDataJs(d) {
  return String((d && d.type) || '') === 'cheap_product';
}

async function getMarketAdOrThrow(adId) {
  const ref = db.collection('ads').doc(adId);
  const snap = await ref.get();
  if (!snap.exists) {
    throw new functions.https.HttpsError('not-found', 'Ad not found');
  }
  if (!isMarketAdDataJs(snap.data())) {
    throw new functions.https.HttpsError(
      'failed-precondition', 'Not a market ad');
  }
  return { ref, snap };
}

async function deleteMarketAdStorageImages(imageUrls) {
  const bucket = admin.storage().bucket();
  for (const raw of imageUrls || []) {
    try {
      const url = String(raw || '');
      const m = url.match(/\/o\/([^?]+)/);
      if (!m) continue;
      const path = decodeURIComponent(m[1]);
      await bucket.file(path).delete();
    } catch (_) { /* best-effort */ }
  }
}

function marketTsToIso(v) {
  if (!v || typeof v.toDate !== 'function') return null;
  return v.toDate().toISOString();
}

const MARKET_SEARCH_MAX_TOKENS = 48;
const MARKET_SEARCH_MIN_LEN = 2;

// Транслитерация — ягона модулда (2026-10-25: кўчирилди, алгоритм ўзгармади; онлайн дўкон индекси ҳам ишлатади).
const { marketToLatin, marketToCyrillic, buildSearchIndexTokens, SEARCH_INDEX_MAX_TOKENS } = require('./search_tokens');

/** Title+description → searchTokens (кирилл + лотин). */
function buildMarketSearchTokens(title, description) {
  const text = `${title || ''} ${description || ''}`.toLowerCase();
  const words = text.split(/[^0-9a-zа-яёўқғҳʻʼ']+/i).filter(
    (w) => w && w.length >= MARKET_SEARCH_MIN_LEN,
  );
  const out = new Set();
  for (const w of words) {
    out.add(w);
    const latin = marketToLatin(w);
    const cyrl = marketToCyrillic(w);
    if (latin.length >= MARKET_SEARCH_MIN_LEN) out.add(latin);
    if (cyrl.length >= MARKET_SEARCH_MIN_LEN) out.add(cyrl);
    if (out.size >= MARKET_SEARCH_MAX_TOKENS) break;
  }
  return Array.from(out).slice(0, MARKET_SEARCH_MAX_TOKENS);
}

function serializeMarketAdForAdmin(doc) {
  const d = doc.data() || {};
  const title = String(d.title || '');
  return {
    id: doc.id,
    ownerId: String(d.ownerId || ''),
    title,
    titleLower: String(d.titleLower || title.toLowerCase()),
    description: String(d.description || ''),
    price: Number(d.price) || 0,
    phone: String(d.phone || ''),
    sellerName: String(d.sellerName || ''),
    imageUrls: Array.isArray(d.imageUrls) ? d.imageUrls : [],
    status: String(d.status || 'active'),
    views: Number(d.views) || 0,
    createdAt: marketTsToIso(d.createdAt),
    updatedAt: marketTsToIso(d.updatedAt),
    publishedAt: marketTsToIso(d.publishedAt),
    adminNote: String(d.adminNote || ''),
    moderatedAt: marketTsToIso(d.moderatedAt),
    moderatedBy: String(d.moderatedBy || ''),
  };
}

/** Admin web: Onlayn BOZOR ro'yxati (Firestore rules custom token bilan emas). */
exports.adminListMarketAds = functions.https.onCall(async (data, context) => {
  await assertAdmin(String(data.adminPhone || ''), context);
  // Энг янгиси биринчи СЕРВЕРДА (2026-10-08): аввал `limit(500)` тартибсиз
  // эди — 500 дан ортиқ эълонда ID тартибида биринчи 500 таси келиб, янги
  // кутаётган эълон рўйхатга тушмай қолиши мумкин эди (нишон эса санарди).
  // Индекс: ads (type ASC, createdAt DESC). `createdAt` ни сервер ёзади.
  // «Яна юклаш» (эга, 2026-10-08): `after` = олдинги жавобдаги `nextCursor`
  // (functions/admin_market_list.js).
  const after = parseMarketAdsCursor(data.after, { admin, functions });
  const { docs, nextCursor } = await listMarketAdsPage(db, { admin }, { after });
  const ads = docs.map(serializeMarketAdForAdmin);
  // Саҳифа ичида — эълон қилинган вақт бўйича (аввалгидек).
  ads.sort((a, b) => {
    const ap = Date.parse(a.publishedAt || a.createdAt || 0) || 0;
    const bp = Date.parse(b.publishedAt || b.createdAt || 0) || 0;
    return bp - ap;
  });
  return { ads, nextCursor };
});

/** Admin web: Onlayn BOZOR e'lonini o'chirish. */
exports.adminDeleteMarketAd = functions.https.onCall(async (data, context) => {
  await assertAdmin(String(data.adminPhone || ''), context);
  const adId = String(data.adId || '').trim();
  if (!adId) {
    throw new functions.https.HttpsError('invalid-argument', 'adId required');
  }
  const { ref, snap } = await getMarketAdOrThrow(adId);
  const existing = snap.data() || {};
  await ref.delete();
  await deleteMarketAdStorageImages(existing.imageUrls || []);
  return { ok: true, adId };
});

/** Admin web: Onlayn BOZOR status (active/inactive). */
exports.adminUpdateMarketAdStatus = functions.https.onCall(async (data, context) => {
  const adminDocId = await assertAdmin(String(data.adminPhone || ''), context);
  const adId = String(data.adId || '').trim();
  const status = String(data.status || '').trim();
  if (!adId) {
    throw new functions.https.HttpsError('invalid-argument', 'adId required');
  }
  if (!ADMIN_MARKET_AD_STATUSES.has(status)) {
    throw new functions.https.HttpsError('invalid-argument', 'Invalid status');
  }
  const { ref } = await getMarketAdOrThrow(adId);
  const patch = {
    status,
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    moderatedAt: admin.firestore.FieldValue.serverTimestamp(),
    moderatedBy: await actorAlias.aliasOf(adminDocId), // S2 (эга 2026-12-15): оммавий эълонда тахаллус
    // Админ рад этди/яширди — эга «Қайта жойлаштириш» билан уни яна
    // `pending`га қайтара олмайди (rules `cheapProductOwnerUpdateOk`).
    // Аввал авто-тасдиқ ёқиқ бўлса рад этилган эълон дарҳол яна очиларди.
    adminRejected: status === 'inactive',
  };
  if (status === 'active') {
    patch.publishedAt = admin.firestore.FieldValue.serverTimestamp();
    // «Бозорлар» 2a (эга 2026-11-15): ягона 30 кунлик муддат — константадан (аввал 60 қотирилган эди).
    patch.expiresAt = marketActiveExpiresAt();
  }
  await ref.update(patch);
  return { ok: true, adId, status };
});

/** Admin web: Onlayn BOZOR e'lonini tahrirlash. */
exports.adminUpdateMarketAd = functions.https.onCall(async (data, context) => {
  const adminDocId = await assertAdmin(String(data.adminPhone || ''), context);
  const adId = String(data.adId || '').trim();
  if (!adId) {
    throw new functions.https.HttpsError('invalid-argument', 'adId required');
  }
  const { ref, snap } = await getMarketAdOrThrow(adId);
  const existing = snap.data() || {};
  const title = String(data.title != null ? data.title : (existing.title || '')).trim();
  if (!title) {
    throw new functions.https.HttpsError('invalid-argument', 'title required');
  }
  const description = String(
    data.description != null ? data.description : (existing.description || ''),
  ).trim();
  const priceRaw = data.price != null ? data.price : existing.price;
  const price = Math.max(0, Math.floor(Number(priceRaw) || 0));
  const phone = String(
    data.phone != null ? data.phone : (existing.phone || ''),
  ).trim();
  const sellerName = String(
    data.sellerName != null ? data.sellerName : (existing.sellerName || ''),
  ).trim();
  const patch = {
    title,
    titleLower: title.toLowerCase(),
    searchTokens: buildMarketSearchTokens(title, description),
    description,
    price,
    phone,
    sellerName,
    adminNote: String(
      data.adminNote != null ? data.adminNote : (existing.adminNote || ''),
    ).trim(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    moderatedAt: admin.firestore.FieldValue.serverTimestamp(),
    moderatedBy: await actorAlias.aliasOf(adminDocId), // S2 (эга 2026-12-15)
  };
  const status = String(data.status || '').trim();
  if (status && ADMIN_MARKET_AD_STATUSES.has(status)) {
    patch.status = status;
    // `adminUpdateMarketAdStatus` билан бир хил: админ «Нофаол» —
    // эга қайта жойлаштира олмайди; «Фаол» — белги ечилади.
    patch.adminRejected = status === 'inactive';
    if (status === 'active') {
      patch.publishedAt = admin.firestore.FieldValue.serverTimestamp();
      patch.expiresAt = marketActiveExpiresAt();
    }
  }
  // phone — owner canonical; админ ҳам ўзгартирмасин
  if (existing.ownerId) {
    patch.phone = canonicalUid(String(existing.ownerId));
  }
  await ref.update(patch);
  return { ok: true, adId };
});

const MARKET_DAILY_AD_LIMIT = 5000;
const MARKET_MAX_PENDING = 5000;
const MARKET_MAX_ACTIVE = 5000;
// «Бозорлар» 2a (эга 2026-11-15): 60 → 30 кун. ⚠️ onAdUpdate/submitMarketAd ЖОНЛИ манбаси бошқа линияда
// (b7b52700 аудит 2026-10-31) — у ерда ҳам 30 қилинмагунча авто-тасдиқ ёқиқ бўлса 60 кун ишлайди.
const MARKET_ACTIVE_TTL_DAYS = 30;
const MARKET_PENDING_TTL_DAYS = 14;
const MARKET_MAX_PRICE = 100000000;
const MARKET_DAILY_REPORT_LIMIT = 20;

function marketActiveExpiresAt() {
  return admin.firestore.Timestamp.fromDate(
    new Date(Date.now() + MARKET_ACTIVE_TTL_DAYS * 24 * 60 * 60 * 1000),
  );
}

/**
 * Эълоннинг ҳудуди: клиент юборган туман (текширилган) ёки эга профили.
 *
 * Текширув шарт — `districtId` фақат ҳақиқий `geo_districts` ҳужжати
 * бўлиши мумкин, акс ҳолда эълон мавжуд бўлмаган туманга ёзилиб,
 * ҳеч кимнинг лентасида кўринмай қоларди. `regionId` клиентдан
 * ОЛИНМАЙДИ — у туман ҳужжатидан ўқилади, шунда икковининг мос
 * келиши кафолатланади.
 */
async function marketAdGeoStamp(uid, data) {
  const districtId = String((data && data.districtId) || '').trim();
  if (districtId) {
    try {
      const snap = await db.collection('geo_districts').doc(districtId).get();
      if (snap.exists) {
        const d = snap.data() || {};
        const regionId = String(d.regionId || '').trim();
        return regionId ? {districtId, regionId} : {districtId};
      }
      console.warn('marketAdGeoStamp: nomaʼlum districtId', districtId);
    } catch (e) {
      console.error('marketAdGeoStamp', districtId, e.message || e);
    }
  }
  return ownerGeoStamp(uid);
}

function marketPendingExpiresAt() {
  return admin.firestore.Timestamp.fromDate(
    new Date(Date.now() + MARKET_PENDING_TTL_DAYS * 24 * 60 * 60 * 1000),
  );
}

function marketPhoneVariants(uid) {
  const u = canonicalUid(uid);
  return [...new Set([
    u,
    u.length >= 12 && u.startsWith('998') ? u.slice(3) : '',
  ].filter((p) => p.length >= 9))];
}

/** Қоида (1..7 расм, эгасининг `ads/{phone}/` йўли) — `market_images.js`да. */
function marketImageUrlsOk(urls, uid) {
  const markers = marketPhoneVariants(uid).flatMap((p) => [
    `ads/${p}/`,
    `ads%2F${p}%2F`,
  ]);
  return marketImages.marketImageUrlsOk(urls, markers);
}

/** Бозор эълони: бир хил (uid, requestId) → доим бир хил ҳужжат id (`jobAdIdFor` намунаси, бошқа префикс). */
function marketAdIdFor(uid, requestId) {
  const h = crypto.createHash('sha256').update(`market:${uid}:${requestId}`).digest('hex');
  return `mad_${h.slice(0, 28)}`;
}

/** Mijoz: Onlayn BOZOR эълон (CF-only, auth + canonical phone + лимитлар). */
exports.submitMarketAd = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Authentication required');
  }
  const uid = canonicalUid(callerPhone(context));
  if (!uid || uid.length < 9) {
    throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
  }
  // F-1 (ega 2026-11-28): eski «Аралаш» e'loni YANGI yaratilmaydi — mahsulot «＋» orqali.
  // O'qish/yozuvdan OLDIN (hech narsa yozilmaydi, limit so'rovlari ham yo'q).
  if (marketAdRetired.MARKET_ADS_RETIRED) {
    console.warn(JSON.stringify({
      module: 'market', action: 'submitMarketAd', result: 'rejected',
      errorCode: marketAdRetired.MARKET_AD_RETIRED, callerTail: uid.slice(-4),
    }));
    throw marketAdRetired.marketAdRetiredError(functions.https.HttpsError);
  }

  const title = String((data && data.title) || '').trim();
  if (title.length < 3 || title.length > 120) {
    throw new functions.https.HttpsError('invalid-argument', 'title 3..120');
  }
  const description = String((data && data.description) || '').trim();
  if (description.length < 3 || description.length > 2000) {
    throw new functions.https.HttpsError('invalid-argument', 'description 3..2000');
  }
  const price = Math.floor(Number((data && data.price)));
  if (!Number.isFinite(price) || price < 1 || price > MARKET_MAX_PRICE) {
    throw new functions.https.HttpsError('invalid-argument', 'price invalid');
  }
  const sellerName = String((data && data.sellerName) || '').trim().slice(0, 80)
    || 'Сотувчи';
  const imageUrls = Array.isArray(data && data.imageUrls) ? data.imageUrls : [];
  if (!marketImageUrlsOk(imageUrls, uid)) {
    throw new functions.https.HttpsError(
      'invalid-argument',
      `imageUrls ${marketImages.MARKET_MIN_IMAGES}..${marketImages.MARKET_MAX_IMAGES} under ads/{uid}/`);
  }

  // C-2 IDEMPOTENT (21-банд): ихтиёрий `requestId` → детерминистик ҳужжат id (`submitJobAd` намунаси).
  // Ўша чақирувчи + ўша `requestId` қайта келса — БИРИНЧИ натижа, иккинчи эълон йўқ ва лимитга
  // ҳисобланмайди. `requestId` йўқ/яроқсиз (эски APK) — аввалги хулқ (авто-id).
  const clientRequestId = String((data && data.requestId) || '').trim();
  const adRef = JOB_AD_REQUEST_ID_RE.test(clientRequestId)
    ? db.collection('ads').doc(marketAdIdFor(uid, clientRequestId)) : null;
  if (adRef) {
    const existing = await adRef.get();
    if (existing.exists) {
      return {
        ok: true, adId: adRef.id, status: String((existing.data() || {}).status || 'pending'), duplicate: true,
      };
    }
  }

  // MEDIUM-4: `cheap_products_home` модули ёпиқ бўлса ЯНГИ эълон йўқ (таҳрир/ўчириш бу ерга келмайди).
  const gate = await moduleGate.moduleOpenFor(db, 'cheap_products_home', uid, { activeDistrictId: data && data.geoDistrictId });
  if (!gate.open) {
    console.log(JSON.stringify({
      module: 'market', action: 'submitMarketAd', result: 'error',
      errorCode: moduleGate.MODULE_CLOSED, moduleStatus: gate.status,
    }));
    throw new functions.https.HttpsError('failed-precondition', moduleGate.MODULE_CLOSED,
      { code: moduleGate.MODULE_CLOSED, moduleId: 'cheap_products_home', status: gate.status });
  }

  const phoneVariants = marketPhoneVariants(uid);
  let activeCount = 0;
  let pendingCount = 0;
  for (const phoneKey of phoneVariants) {
    const [activeAgg, pendingAgg] = await Promise.all([
      db.collection('ads')
        .where('type', '==', 'cheap_product')
        .where('ownerId', '==', phoneKey)
        .where('status', '==', 'active')
        .count()
        .get(),
      db.collection('ads')
        .where('type', '==', 'cheap_product')
        .where('ownerId', '==', phoneKey)
        .where('status', '==', 'pending')
        .count()
        .get(),
    ]);
    activeCount += activeAgg.data().count || 0;
    pendingCount += pendingAgg.data().count || 0;
  }
  if (activeCount >= MARKET_MAX_ACTIVE) {
    throw new functions.https.HttpsError(
      'resource-exhausted', 'Active ad limit reached');
  }
  if (pendingCount >= MARKET_MAX_PENDING) {
    throw new functions.https.HttpsError(
      'resource-exhausted', 'Pending ad limit reached');
  }

  const dayStart = new Date();
  dayStart.setHours(0, 0, 0, 0);
  let todayCount = 0;
  for (const phoneKey of phoneVariants) {
    const recentAgg = await db.collection('ads')
      .where('type', '==', 'cheap_product')
      .where('ownerId', '==', phoneKey)
      .where('createdAt', '>=', admin.firestore.Timestamp.fromDate(dayStart))
      .count()
      .get();
    todayCount += recentAgg.data().count || 0;
    if (todayCount >= MARKET_DAILY_AD_LIMIT) break;
  }
  if (todayCount >= MARKET_DAILY_AD_LIMIT) {
    throw new functions.https.HttpsError(
      'resource-exhausted', 'Daily ad limit reached');
  }

  const autoApprove = await isMarketAutoApproveEnabled();
  const expiresAt = autoApprove
    ? marketActiveExpiresAt()
    : admin.firestore.Timestamp.fromDate(
      new Date(Date.now() + MARKET_PENDING_TTL_DAYS * 24 * 60 * 60 * 1000),
    );

  // ҲУДУД — МАҲСУЛОТНИКИ, сотувчиникимас (аудит, 2026-09-27).
  //
  // Илгари бу ерда фақат `ownerGeoStamp(uid)` бор эди, яъни эълонга
  // сотувчининг ЯШАШ ЖОЙИ ёзиларди. Помидор сотилганда иккиси устма-уст
  // тушади, лекин уй/ер/машина сотилганда йўқ: Тошкентда яшаб Хоразмдаги
  // уйини сотаётган одамнинг эълони Тошкентга тушар ва хоразмлик харидор
  // уни ҚИДИРУВДА ТОПА ОЛМАС эди.
  //
  // Энди клиент маҳсулот ҳудудини юборади ва у `geo_districts` бўйича
  // ТЕКШИРИЛАДИ (ёлғон id ўтиб кетмасин). Юборилмаса — эски хулқ:
  // профилдан олинади. Play'даги жорий версия шу йўл билан ишлайверади.
  const geo = await marketAdGeoStamp(uid, data);

  const payload = {
    type: 'cheap_product',
    ownerId: uid,
    title,
    titleLower: title.toLowerCase(),
    searchTokens: buildMarketSearchTokens(title, description),
    description,
    price,
    phone: uid,
    sellerName,
    // Hudud serverda aniqlanadi (qarang: ownerGeoStamp).
    ...geo,
    imageUrls: imageUrls.map((u) => String(u)),
    status: autoApprove ? 'active' : 'pending',
    views: 0,
    expiresAt,
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  };
  if (autoApprove) {
    payload.publishedAt = admin.firestore.FieldValue.serverTimestamp();
    payload.moderatedBy = 'auto';
    payload.moderatedAt = admin.firestore.FieldValue.serverTimestamp();
  }

  if (adRef) {
    try {
      await adRef.create(payload);
    } catch (e) {
      // Пойга: ўша `requestId` билан параллел чақирув биринчи яратди — ўшани қайтарамиз.
      if (e && (e.code === 6 || /ALREADY_EXISTS/i.test(String(e.message || '')))) {
        const ex = (await adRef.get()).data() || {};
        return { ok: true, adId: adRef.id, status: String(ex.status || payload.status), duplicate: true };
      }
      throw e;
    }
    return { ok: true, adId: adRef.id, status: payload.status };
  }
  const ref = await db.collection('ads').add(payload);
  return { ok: true, adId: ref.id, status: payload.status };
});

/** Mijoz: Onlayn BOZOR шикоят → reports (CF-only). */
exports.submitMarketComplaint = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Authentication required');
  }
  const uid = canonicalUid(callerPhone(context));
  if (!uid || uid.length < 9) {
    throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
  }
  const adId = String((data && data.adId) || '').trim();
  const reason = String((data && data.reason) || '').trim();
  if (!adId) {
    throw new functions.https.HttpsError('invalid-argument', 'adId required');
  }
  if (reason.length < 3 || reason.length > 300) {
    throw new functions.https.HttpsError('invalid-argument', 'reason 3..300');
  }

  const { snap } = await getMarketAdOrThrow(adId);
  const ad = snap.data() || {};
  const owner = canonicalUid(String(ad.ownerId || ''));
  if (owner && owner === uid) {
    throw new functions.https.HttpsError(
      'failed-precondition', 'Cannot report own ad');
  }

  const dayStart = new Date();
  dayStart.setHours(0, 0, 0, 0);
  const todaySnap = await db.collection('reports')
    .where('type', '==', 'market_ad')
    .where('reporterId', '==', uid)
    .where('createdAt', '>=', admin.firestore.Timestamp.fromDate(dayStart))
    .limit(MARKET_DAILY_REPORT_LIMIT + 1)
    .get();
  if (todaySnap.size >= MARKET_DAILY_REPORT_LIMIT) {
    throw new functions.https.HttpsError(
      'resource-exhausted', 'Daily complaint limit reached');
  }

  const openSnap = await db.collection('reports')
    .where('type', '==', 'market_ad')
    .where('reporterId', '==', uid)
    .where('targetId', '==', adId)
    .where('status', '==', 'open')
    .limit(1)
    .get();
  if (!openSnap.empty) {
    return { ok: true, reportId: openSnap.docs[0].id, duplicate: true };
  }

  const ref = db.collection('reports').doc();
  await ref.set({
    type: 'market_ad',
    reporterId: uid,
    targetId: adId,
    reason,
    status: 'open',
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  return { ok: true, reportId: ref.id };
});

const ADMIN_ORDER_STATUSES = new Set([
  'new', 'accepted', 'ready', 'in_delivery', 'delivered', 'rejected',
]);

/**
 * Админ доскаси (`admin_orders_screen.dart` `_nextActions`) таклиф қиладиган
 * ўтишлар — сервер ҳам ФАҚАТ шуларни қабул қилади. Аввал ҳар қандай
 * статус текширувсиз ёзиларди: эски snapshot'дан қурилган «Қабул» bulk
 * тугмаси мижоз бекор қилган (пули қайтган) буюртмани `accepted`га
 * тирилтира оларди. `delivered`/`rejected`/`cancelled` — якуний.
 */
//
// Эга қарори 2026-10-08:
//   - `ready → in_delivery` («Курьерда») админдан олиб ташланди: буюртмани
//     курьер иловаси олади (`courierCreateRoute` — `courierId` +
//     `deliveryRouteId`); админ қўйгани курьерсиз «етим» буюртма қиларди.
//   - `→ delivered` фақат `paymentStatus == 'paid'` бўлса: аввал тўлов
//     ёзувисиз `paid` деб белгиларди (курьер нақди ҳисобга тушмасди).
//   - Эски тугмадан қолган етим `in_delivery` (курьерсиз) буюртмани курьер
//     навбатига (`ready`) қайтариш мумкин — акс ҳолда абадий қотиб қоларди.
const ADMIN_ORDER_TRANSITIONS = {
  new: ['accepted', 'rejected'],
  accepted: ['ready', 'rejected'],
  ready: ['rejected'],
  in_delivery: ['delivered', 'ready'],
  courier: ['delivered', 'ready'],
};
// Курьер олиб кетган / етиб келган буюртмани админ рад этмайди
// (`customerCancelOrder` билан бир хил чегара).
const ORDER_FS_COURIER_HOLDS = new Set(['courier_picked', 'arrived', 'completed']);

/** @returns {string|null} рад сабаби (diagnostic code) ёки null */
function adminOrderTransitionError(od, next) {
  const cur = String(od.status || '').trim();
  const allowed = ADMIN_ORDER_TRANSITIONS[cur] || [];
  if (!allowed.includes(next)) return 'ORDER_TRANSITION_NOT_ALLOWED';
  const fs = String(od.fulfillmentStatus || '').trim().toLowerCase();
  if (next === 'rejected' && ORDER_FS_COURIER_HOLDS.has(fs)) {
    return 'ORDER_HELD_BY_COURIER';
  }
  if (next === 'delivered' && String(od.paymentStatus || '').trim() !== 'paid') {
    return 'ORDER_NOT_PAID';
  }
  // Курьери бор буюртмани навбатга қайтармаймиз (курьер маршрутида).
  if (next === 'ready' && (cur === 'in_delivery' || cur === 'courier')
      && String(od.courierId || '').trim() !== '') {
    return 'ORDER_HELD_BY_COURIER';
  }
  return null;
}

/**
 * Битта буюртмага админ статусини транзакцияда қўллайди.
 * @returns {{orderId, status, unchanged?, skipped?, walletRefund?}}
 */
async function applyAdminOrderStatus(orderId, status, adminUid) {
  const ref = db.collection('orders').doc(orderId);
  return db.runTransaction(async (t) => {
    const snap = await t.get(ref);
    if (!snap.exists) {
      return { orderId, status, skipped: 'ORDER_NOT_FOUND' };
    }
    const od = snap.data() || {};
    if (String(od.status || '').trim() === status) {
      return { orderId, status, unchanged: true };
    }
    // Restoran buyurtmasining holati `restaurantStatus` jadvalidan hosil
    // bo'ladi (restaurant_orders.js); admin doskasi uni eski `status` orqali
    // o'zgartirsa ikki holat ajraladi. Admin uchun alohida vosita keyin.
    if (String(od.type || '') === 'restaurant') {
      return { orderId, status, skipped: 'RESTAURANT_ORDER_READONLY', from: String(od.status || '') };
    }
    // Бизнес буюртмаси ҳам — ҳолати `businessStatus` жадвалидан (business_orders.js).
    if (isBusinessOrder(od)) {
      return { orderId, status, skipped: 'BUSINESS_ORDER_READONLY', from: String(od.status || '') };
    }
    const err = adminOrderTransitionError(od, status);
    if (err) {
      return { orderId, status, skipped: err, from: String(od.status || '') };
    }
    if (status === 'rejected') {
      const cancelCtx = await prepareOrderCancelInTx(t, ref, od);
      const walletRefund = commitOrderCancelInTx(t, cancelCtx, {
        orderPatch: {
          ...buildOrderStatusPatch('rejected'),
          rejectedBy: adminUid,
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        },
        actorUid: adminUid,
        actorRole: 'admin',
        createdBy: 'adminSetOrderStatus',
        reason: 'Админ рад этди',
      });
      return { orderId, status, walletRefund };
    }
    t.update(ref, buildOrderStatusPatch(status));
    // Эга 2026-12-03 аудит «тузат»: админ ҳолат ўзгариши ҳам аудитда (айниқса «Етказилди» — курьер кодисиз ёпилади).
    t.set(db.collection('admin_audit').doc(), {
      kind: 'order_status_set', actor: adminUid, target: `orders/${orderId}`, from: String(od.status || ''), to: status,
      subtype: String(od.subtype || ''), courierId: String(od.courierId || ''),
      ...(od.smDeliveryCodeRequired === true && status === 'delivered' ? { deliveryCodeBypassed: true } : {}),
      at: admin.firestore.FieldValue.serverTimestamp(),
    });
    return { orderId, status };
  });
}

/** Admin web: буюртма status (Firestore rules `isAdmin()` custom token bilan ишламайди). */
exports.adminSetOrderStatus = functions.https.onCall(async (data, context) => {
  const adminUid = await assertOpsAdmin(String(data.adminPhone || ''), context);
  const orderId = String(data.orderId || '').trim();
  const status = String(data.status || '').trim();
  if (!orderId) {
    throw new functions.https.HttpsError('invalid-argument', 'orderId required');
  }
  if (!ADMIN_ORDER_STATUSES.has(status)) {
    throw new functions.https.HttpsError('invalid-argument', 'Invalid status');
  }
  const res = await applyAdminOrderStatus(orderId, status, adminUid);
  if (res.skipped === 'ORDER_NOT_FOUND') {
    throw new functions.https.HttpsError('not-found', 'Order not found');
  }
  if (res.skipped) {
    console.warn(JSON.stringify({
      action: 'adminSetOrderStatus', result: 'refused', errorCode: res.skipped,
      orderId, from: res.from, to: status, userId: adminUid,
    }));
    throw new functions.https.HttpsError(
        'failed-precondition',
        'Буюртма ҳолати ўзгарган — бу амални бажариб бўлмайди. Саҳифани янгиланг.',
        { code: res.skipped, from: res.from || '' },
    );
  }
  return { ok: true, orderId, status, walletRefund: res.walletRefund || 0 };
});

/** Admin web: бир нечта буюртма status (Kanban ustun tugmasi). */
exports.adminSetOrderStatusBatch = functions.https.onCall(async (data, context) => {
  const adminUid = await assertOpsAdmin(String(data.adminPhone || ''), context);
  const status = String(data.status || '').trim();
  const orderIds = Array.isArray(data.orderIds)
    ? [...new Set(data.orderIds.map((id) => String(id || '').trim()).filter(Boolean))]
    : [];
  if (orderIds.length === 0) {
    throw new functions.https.HttpsError('invalid-argument', 'orderIds required');
  }
  if (orderIds.length > 200) {
    throw new functions.https.HttpsError('invalid-argument', 'Too many orders (max 200)');
  }
  if (!ADMIN_ORDER_STATUSES.has(status)) {
    throw new functions.https.HttpsError('invalid-argument', 'Invalid status');
  }
  // Ҳар буюртма — ўз транзакцияси (ўтиш текшируви + рад этишда қайтариш).
  // Ҳолати ўзгариб кетган буюртма ўтказиб юборилади, қолганлари ишлайди.
  let updated = 0;
  let walletRefund = 0;
  const skipped = [];
  for (const orderId of orderIds) {
    let res;
    try {
      res = await applyAdminOrderStatus(orderId, status, adminUid);
    } catch (e) {
      // Битта буюртманинг хатоси (масалан, REFUND_ACCOUNT_NOT_FOUND)
      // қолганларини тўхтатмайди — ўтказиб юборилганлар рўйхатига.
      if (!(e instanceof functions.https.HttpsError)) throw e;
      skipped.push({ orderId, code: e.message, from: '' });
      continue;
    }
    if (res.skipped) {
      skipped.push({ orderId, code: res.skipped, from: res.from || '' });
      continue;
    }
    if (!res.unchanged) updated += 1;
    walletRefund += res.walletRefund || 0;
  }
  if (skipped.length > 0) {
    console.warn(JSON.stringify({
      action: 'adminSetOrderStatusBatch', result: 'partial', to: status,
      userId: adminUid, skipped,
    }));
  }
  return { ok: true, updated, status, skipped, walletRefund };
});

/** Admin: sell_submission → collection_task (йiғib оlish). */
exports.adminCreateCollectionTask = functions.https.onCall(async (data, context) => {
  try {
    const adminUid = await assertAdmin(String(data.adminPhone || ''), context);
    const submissionId = String(data.submissionId || '').trim();
    const courierPhone = String(data.courierPhone || '');
    const itemsIn = Array.isArray(data.items) ? data.items : [];

    if (!submissionId) {
      throw new functions.https.HttpsError('invalid-argument', 'submissionId required');
    }
    if (itemsIn.length < 1) {
      throw new functions.https.HttpsError('invalid-argument', 'items required');
    }

    const submissionRef = db.collection('sell_submissions').doc(submissionId);
    const submissionSnap = await submissionRef.get();
    if (!submissionSnap.exists) {
      throw new functions.https.HttpsError('not-found', 'submission not found');
    }
    const submission = submissionSnap.data() || {};

    // «Етказилмади» (эга, 2026-10-31): боғлиқ вазифа `failed` бўлса (inCollection ўчирилган) —
    // шу ариза бўйича ЯНГИ вазифа очиш мумкин. Акс ҳолда аввалгидек рад.
    const linkedTaskFailed = async (sub, getter) => {
      const linkedId = String(sub.collectionTaskId || '').trim();
      if (!linkedId || linkedId.includes('/') || sub.inCollection === true) return false;
      const ls = await getter(db.collection('collection_tasks').doc(linkedId));
      return ls.exists && String((ls.data() || {}).status || '') === 'failed';
    };
    if (submission.inCollection === true
        || (submission.collectionTaskId && !(await linkedTaskFailed(submission, (r) => r.get())))) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'submission already in collection',
      );
    }

    const courierId = await resolveAuthorizedCourierUid(courierPhone);

    // K-5 (ega qarori 2026-10-08): narx, nom va birlik — KATALOGDAN, shu
    // paytda qotadi (yakunlashda shu narx ishlatiladi). Klient narxi — faqat log.
    for (let i = 0; i < itemsIn.length; i += 1) {
      const row = itemsIn[i] || {};
      if (!String(row.code || '').trim()) {
        throw new functions.https.HttpsError('invalid-argument', `items[${i}]: code required`);
      }
      const qty = Number(row.qty);
      if (!Number.isFinite(qty) || qty <= 0) {
        throw new functions.https.HttpsError(
          'invalid-argument',
          `items[${i}]: qty must be positive`,
        );
      }
    }
    const catalog = await procurementCatalog.load(itemsIn.map((r) => (r || {}).code));
    const normalizedItems = [];
    let totalValue = 0;
    for (let i = 0; i < itemsIn.length; i += 1) {
      const row = itemsIn[i] || {};
      const c = catalog.get(String(row.code).trim());
      const qty = Number(row.qty);
      procurementCatalog.logMismatch('adminCreateCollectionTask', submissionId, c.code, row.unitPrice, c.price);
      const lineTotal = Math.round(qty * c.price);
      totalValue += lineTotal;
      normalizedItems.push({
        code: c.code,
        label: c.label,
        unit: c.unit,
        qty,
        unitPrice: c.price,
        lineTotal,
        priceSource: 'catalog',
        catalogUpdatedAt: c.updatedAt,
      });
    }

    const customerUid = digits(submission.userId || submission.userPhone || '');
    const customerPhone = digits(submission.userPhone || submission.userId || '');
    const taskRef = db.collection('collection_tasks').doc();

    await db.runTransaction(async (t) => {
      const freshSubmission = await t.get(submissionRef);
      if (!freshSubmission.exists) {
        throw new functions.https.HttpsError('not-found', 'submission not found');
      }
      const fresh = freshSubmission.data() || {};
      if (fresh.inCollection === true
          || (fresh.collectionTaskId && !(await linkedTaskFailed(fresh, (r) => t.get(r))))) {
        throw new functions.https.HttpsError(
          'failed-precondition',
          'submission already in collection',
        );
      }

      t.set(taskRef, {
        submissionId,
        customerPhone,
        customerUid,
        customerName: String(fresh.userName || ''),
        pickupAddress: String(fresh.pickupAddress || ''),
        pickupLat: fresh.pickupLat != null ? Number(fresh.pickupLat) : null,
        pickupLng: fresh.pickupLng != null ? Number(fresh.pickupLng) : null,
        items: normalizedItems,
        totalValue,
        courierId,
        status: 'assigned',
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
        createdBy: adminUid,
      });

      t.update(submissionRef, {
        status: 'reviewed',
        collectionTaskId: taskRef.id,
        inCollection: true,
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
    });

    return { ok: true, taskId: taskRef.id, totalValue };
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('adminCreateCollectionTask:', e);
    const msg = e && e.message ? String(e.message) : 'adminCreateCollectionTask failed';
    throw new functions.https.HttpsError('internal', msg);
  }
});

/** Админ — омбор (`warehouse_stock`) ҳолатини ўқиш (read-only).
 *  Веб-админ Firestore'да isAdmin() эмас, шунинг учун Admin SDK орқали ўқиймиз.
 */
exports.adminGetWarehouseStock = functions.https.onCall(async (data, context) => {
  try {
    await assertAdmin(String(data.adminPhone || ''), context);

    const snap = await db.collection('warehouse_stock').get();
    const items = snap.docs.map((doc) => {
      const d = doc.data() || {};
      const updatedAt = d.updatedAt;
      let updatedAtMs = null;
      if (updatedAt && typeof updatedAt.toMillis === 'function') {
        updatedAtMs = updatedAt.toMillis();
      }
      return {
        code: String(d.code || doc.id),
        label: String(d.label || ''),
        unit: String(d.unit || ''),
        quantity: Number(d.quantity) || 0,
        updatedAt: updatedAtMs,
      };
    });

    items.sort((a, b) => a.label.localeCompare(b.label));

    return { items };
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('adminGetWarehouseStock:', e);
    const msg = e && e.message ? String(e.message) : 'adminGetWarehouseStock failed';
    throw new functions.https.HttpsError('internal', msg);
  }
});

/** Курьер: йиғиб оlish манзилига етиб келди — мижозга қўнғироқли хабар. */
exports.courierMarkCollectionArrived = functions.https.onCall(async (data, context) => {
  try {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Login required');
    }
    // C-8 каби: иккала томон ҳам канон (998…) шаклда — илова 9 рақамли
    // `user_phone` юборади, `task.courierId` эса канон сақланади.
    const courierId = canonicalUid(assertCourierPhone(data.courierPhone));
    if (canonicalUid(callerPhone(context)) !== courierId) {
      throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
    }
    // 'finish': vazifa shu kuryerniki ekani pastda (`task.courierId`) tekshiriladi.
    await resolveAuthorizedCourierUid(data.courierPhone, COURIER_AUTH_MODES.finish);

    const taskId = String(data.taskId || '').trim();
    if (!taskId) {
      throw new functions.https.HttpsError('invalid-argument', 'taskId required');
    }

    const taskRef = db.collection('collection_tasks').doc(taskId);
    // Ўқиш → текширув → ёзув БИТТА транзакцияда (22-қоида): «етказилмади» якуни (`failed`,
    // delivery_failed.js) ёки параллел иккинчи чақирув билан пойга бўлмасин. Текширувлар ва
    // хато матнлари аввалгидек.
    const outcome = await db.runTransaction(async (t) => {
      const taskSnap = await t.get(taskRef);
      if (!taskSnap.exists) {
        throw new functions.https.HttpsError('not-found', 'task not found');
      }
      const cur = taskSnap.data() || {};
      if (canonicalUid(String(cur.courierId || '')) !== courierId) {
        throw new functions.https.HttpsError('permission-denied', 'Not your task');
      }
      if (!['assigned', 'collecting'].includes(String(cur.status || ''))) {
        throw new functions.https.HttpsError('failed-precondition', 'task not active');
      }
      if (cur.arrivedAt) return { idempotent: true, task: cur };
      const patch = {
        arrivedAt: admin.firestore.FieldValue.serverTimestamp(),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      };
      if (String(cur.status || '') === 'assigned') {
        patch.status = 'collecting';
      }
      t.update(taskRef, patch);
      return { idempotent: false, task: cur };
    });
    if (outcome.idempotent) {
      return { ok: true, idempotent: true, taskId };
    }
    const task = outcome.task;

    try {
      const customerPhone = task.customerPhone || task.customerUid || '';
      await notifyCourierArrivedToCustomer(customerPhone, {
        taskId,
        module: 'collection',
      });
    } catch (e) {
      console.error('courierMarkCollectionArrived notify:', e.message || e);
    }

    return { ok: true, taskId };
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('courierMarkCollectionArrived:', e);
    const msg = e && e.message ? String(e.message) : 'courierMarkCollectionArrived failed';
    throw new functions.https.HttpsError('internal', msg);
  }
});

// ── Йиғиб олиш: якун ядроси — курьер ҳам, мижоз тасдиғи ҳам шуни ишлатади (D2/D7, 7-қоида) ─────────
// Мижоз тасдиғи ёқилган бўлса (`server_config/customer_confirm`) курьер ЯКУНЛАМАЙДИ: киритган
// сон/нақд вазифага «кутиш белгиси» сифатида ёзилади, мижоз «ҳа» деганидан КЕЙИН шу ядро
// (католог/режа билан қайта текширилиб) ишга тушади. Пул калитлари ўзгармаган
// (`bonus:collection_{taskId}`), шунинг учун қайта уриниш икки марта тўламайди.
const COLLECTION_ACTIVE_STATUSES = ['assigned', 'collecting'];

/**
 * Курьер чақируви текширувлари (тартиб ЎЗГАРМАГАН). `alreadyCompleted` — идемпотент жавоб.
 * Аввалги коддаги `courierFinalizeCollection` текширувлари билан айнан бир хил.
 */
function collectionValidate(task, { courierId, taskId, itemsIn }) {
  // F9 (audit 2026-10-16): egalik AVVAL — begona kuryer yakunlangan vazifaning
  // pul natijasini (idempotent javob) ko'rmasin.
  // `courierId` — канон (998…); эски вазифада 9 рақамли қолган бўлса ҳам бир хил шахс.
  if (canonicalUid(String(task.courierId || '')) !== courierId) {
    throw new functions.https.HttpsError('permission-denied', 'Not your task');
  }
  // Idempotency: якунланган бўлса — сақланган натижани қайтарамиз.
  if (task.status === 'completed') {
    return {
      alreadyCompleted: {
        ok: true,
        alreadyCompleted: true,
        V: parseInt(String(task.finalValue ?? 0), 10) || 0,
        cashGiven: parseInt(String(task.cashGiven ?? 0), 10) || 0,
        walletDelta: parseInt(String(task.walletDelta ?? 0), 10) || 0,
        walletCredit: parseInt(String(task.walletCredited ?? 0), 10) || 0,
        withdrawnFromBalance:
          parseInt(String(task.withdrawnFromBalance ?? 0), 10) || 0,
        newBalance: null,
      },
    };
  }
  // Ega qarori 2026-10-08: kuryer o'zi mijoz bo'lgan vazifani yakunlamaydi —
  // yakun mijoz hamyoniga pul yozadi (qiymat kuryer kiritgan qatorlardan).
  if (courierAuth.isOwnOrder({ userPhone: task.customerPhone || task.customerUid }, courierId)) {
    console.warn(JSON.stringify({
      action: 'courierFinalizeCollection', taskId, result: 'denied', errorCode: 'COURIER_OWN_ORDER',
    }));
    throw new functions.https.HttpsError('permission-denied', 'Own order', { reason: 'COURIER_OWN_ORDER' });
  }
  if (!COLLECTION_ACTIVE_STATUSES.includes(String(task.status || ''))) {
    throw new functions.https.HttpsError('failed-precondition', 'task not active');
  }
  if (!task.arrivedAt) {
    throw new functions.https.HttpsError('failed-precondition', 'arrived first');
  }

  // K-5 (ega qarori 2026-10-08): narx VAZIFA YARATILGANDA qotgan —
  // `task.items` (server yozgan, `adminCreateCollectionTask` katalogdan).
  // Kuryer faqat kod va miqdorni beradi; vazifada yo'q mahsulot — rad.
  const snapshotByCode = new Map();
  for (const it of (Array.isArray(task.items) ? task.items : [])) {
    const code = String((it || {}).code || '').trim();
    if (code && !snapshotByCode.has(code)) snapshotByCode.set(code, it);
  }
  const normalizedItems = [];
  let totalValue = 0;
  for (let i = 0; i < itemsIn.length; i += 1) {
    const row = itemsIn[i] || {};
    const code = String(row.code || '').trim();
    const qty = Number(row.qty);
    if (!code) {
      throw new functions.https.HttpsError('invalid-argument', `items[${i}]: code required`);
    }
    if (!Number.isFinite(qty) || qty <= 0) {
      throw new functions.https.HttpsError(
        'invalid-argument',
        `items[${i}]: qty must be positive`,
      );
    }
    const snap = snapshotByCode.get(code);
    if (!snap) {
      throw new functions.https.HttpsError('failed-precondition', `Vazifada yo'q mahsulot: ${code}`,
        { reason: 'ITEM_NOT_IN_TASK', code });
    }
    const unitPrice = parseInt(String(snap.unitPrice ?? 0), 10);
    if (!Number.isFinite(unitPrice) || unitPrice < 0) {
      throw new functions.https.HttpsError('failed-precondition', `Vazifa narxi noto'g'ri: ${code}`,
        { reason: 'TASK_PRICE_INVALID', code });
    }
    procurementCatalog.logMismatch('courierFinalizeCollection', taskId, code, row.unitPrice, unitPrice);
    const label = String(snap.label || code);
    const unit = String(snap.unit || '');
    const lineTotal = Math.round(qty * unitPrice);
    totalValue += lineTotal;
    normalizedItems.push({ code, label, unit, qty, unitPrice, lineTotal });
  }
  return { normalizedItems, totalValue };
}

/** Mijoz `users` hujjati ref'i (12 xonali, bo'lmasa 9 xonali) — avvalgi mantiq. */
async function resolveCollectionCustomerRef(task) {
  const customerPhone = String(task.customerPhone || task.customerUid || '');
  const uid9 = userUid(customerPhone);
  const uid12 = canonicalUid(customerPhone);
  let customerRef = db.collection('users').doc(uid12);
  let customerSnap = await customerRef.get();
  if (!customerSnap.exists && uid9 !== uid12) {
    customerRef = db.collection('users').doc(uid9);
    customerSnap = await customerRef.get();
  }
  if (!customerSnap.exists) {
    throw new functions.https.HttpsError('not-found', 'customer user not found');
  }
  return customerRef;
}

/** `cashGiven > V + balans` — avvalgi xabar matni o'zgarmagan. */
function assertCollectionCash(cashGiven, totalValue, prevBalance) {
  const maxCash = totalValue + prevBalance;
  if (cashGiven > maxCash) {
    throw new functions.https.HttpsError(
      'failed-precondition',
      `cash_exceeds_balance: cashGiven ${cashGiven} > max ${maxCash} ` +
        `(V ${totalValue} + balance ${prevBalance})`,
    );
  }
}

/**
 * Бир атом транзакция: status guard (идемпотентлик) + баланс текшируви
 * + барча ёзувлар. M (нақд) V дан ошса — фарқ мижоз кошелёгидан олинади.
 * `confirmStep` бўш — курьер йўли; тўлдирилган — мижоз тасдиғи (белги ўчади, из қолади).
 */
async function collectionCommitInTx(t, {
  taskRef, taskId, courierId, customerRef, task, normalizedItems, totalValue, cashGiven, confirmStep,
}) {
  const walletDelta = totalValue - cashGiven; // ишорали: + кредит, - ечиш
  const withdrawnFromBalance = Math.max(0, cashGiven - totalValue);
  const walletCredit = Math.max(0, totalValue - cashGiven);

  const fresh = await t.get(taskRef);
  const freshData = fresh.data() || {};
  if (!fresh.exists || !COLLECTION_ACTIVE_STATUSES.includes(String(freshData.status || ''))) {
    throw new functions.https.HttpsError('failed-precondition', 'task not active');
  }

  const customerInTxn = await t.get(customerRef);
  const prevBalance =
    parseInt(String(customerInTxn.data()?.bonusBalance ?? 0), 10) || 0;

  assertCollectionCash(cashGiven, totalValue, prevBalance);
  const newBalance = prevBalance + walletDelta;

  // Ledger ko'zgusi (READ fazasi) — kredit→admin_clearing, naqd echish→admin_cash.
  const bonusFunding = walletDelta >= 0 ? 'admin_clearing' : 'admin_cash';
  const bonusCtx = await settlementLedger.prepareBonusInTx(t, db, customerRef.id, {
    idempotencyKey: `collection_${taskId}`,
    fundingAccount: bonusFunding,
  });
  // D5: kuryer haqi = finalValue'dan foiz (o'qish fazasida); ledger'ga YOZILMAYDI.
  const payoutSettings = await courierTaskPayout.readSettingsInTx(t, db);
  const fields = courierTaskPayout.buildPayout('collection', taskId, totalValue, payoutSettings, courierId);

  t.update(customerRef, {
    bonusBalance: admin.firestore.FieldValue.increment(walletDelta),
    balanceUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  if (totalValue > 0) {
    t.set(customerRef.collection('wallet_ledger').doc(), {
      type: 'supplier_credit',
      amount: totalValue,
      module: 'collection',
      refType: 'collection',
      refId: taskId,
      meta: { totalValue, cashGiven },
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      createdBy: 'courier_collection',
    });
  }
  if (cashGiven > 0) {
    t.set(customerRef.collection('wallet_ledger').doc(), {
      type: 'collection_cashout',
      amount: -cashGiven,
      module: 'collection',
      refType: 'collection',
      refId: taskId,
      meta: { totalValue, withdrawnFromBalance },
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      createdBy: 'courier_collection',
    });
  }

  // Ledger ko'zgusi (WRITE fazasi) — net walletDelta (signed).
  if (walletDelta !== 0) {
    settlementLedger.commitBonusInTx(t, bonusCtx, {
      delta: walletDelta,
      kind: 'collection',
      refType: 'collection',
      refId: taskId,
      meta: { module: 'collection', totalValue, cashGiven },
      postedBy: 'courier_collection',
      postedRole: 'courier',
    });
  }

  for (let i = 0; i < normalizedItems.length; i += 1) {
    const item = normalizedItems[i];
    t.set(
      db.collection('warehouse_stock').doc(item.code),
      {
        code: item.code,
        label: item.label,
        unit: item.unit,
        quantity: admin.firestore.FieldValue.increment(item.qty),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      },
      { merge: true },
    );
  }

  t.update(taskRef, {
    status: 'completed',
    completedAt: admin.firestore.FieldValue.serverTimestamp(),
    cashGiven,
    walletDelta,
    walletCredited: walletCredit,
    withdrawnFromBalance,
    finalItems: normalizedItems,
    finalValue: totalValue,
    ...customerConfirm.clearPatch(freshData),
    ...(confirmStep ? customerConfirm.confirmedPatch(confirmStep, courierId) : {}),
  });
  // D5: kuryer haqi - SERVERGA XOS hujjatga (vazifa hujjatini mijoz/kuryer o'qiydi).
  courierTaskPayout.writePayoutInTx(
    t, db, 'collection', taskId, fields, admin.firestore.FieldValue.serverTimestamp());

  const submissionId = String(task.submissionId || '');
  if (submissionId) {
    t.set(
      db.collection('sell_submissions').doc(submissionId),
      {
        status: 'reviewed',
        collectionCompleted: true,
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      },
      { merge: true },
    );
  }
  return { fields, newBalance, walletDelta, walletCredit, withdrawnFromBalance };
}

/** Tranzaksiyadan KEYIN: kuryer haqi jurnali + mijozga dalolatnoma push'i (xato oqimni to'xtatmaydi). */
async function collectionAfterCommit({
  taskId, customerRef, normalizedItems, totalValue, cashGiven, commit,
}) {
  courierTaskPayout.logPayout('collection', taskId, commit.fields);

  const receiptLines = [];
  receiptLines.push(`Маҳсулотлар қабул қилинди: ${totalValue} сўм.`);
  for (let i = 0; i < normalizedItems.length; i += 1) {
    const it = normalizedItems[i];
    receiptLines.push(
      `• ${it.label}: ${it.qty}${it.unit ? ` ${it.unit}` : ''} × ${it.unitPrice} = ${it.lineTotal} сўм`,
    );
  }
  if (cashGiven > 0) {
    receiptLines.push(`💵 Нақд берилди: ${cashGiven} сўм.`);
  }
  if (commit.walletCredit > 0) {
    receiptLines.push(`💼 Кошелёкка қўшилди: ${commit.walletCredit} сўм.`);
  }
  if (commit.withdrawnFromBalance > 0) {
    receiptLines.push(
      `💼 Кошелёкдан нақд олинди: ${commit.withdrawnFromBalance} сўм.`,
    );
  }
  receiptLines.push(`💼 Янги баланс: ${commit.newBalance} сўм`);

  try {
    await notifyUserInApp({
      userId: customerRef.id,
      title: '✅ Маҳсулот қабул қилинди',
      body: receiptLines.join('\n'),
      category: 'order',
      source: 'collection_receipt',
      dataType: 'order_payment',
      screen: 'profile',
      extraData: { taskId },
    });
  } catch (e) {
    console.error('courierFinalizeCollection receipt push:', e.message || e);
  }
}

/**
 * Мижоз тасдиғи сўрови: ЯГОНА транзакцияда авваламбор барча текширувлар (худди якундагидек),
 * кейин кутиш белгиси ёзилади (пул/ҳолат ўзгармайди). Белги бор ва киритилган сон/нақд
 * БИР ХИЛ бўлса — ўша жавоб; ФАРҚ қилса — рад (мижоз кўрган рақамлар тасдиқдан олдин
 * жимгина алмашиб қолмасин, 14-қоида); тузатиш — админ ёки белгини бекор қилиш (очиқ савол).
 */
async function collectionRequestConfirm({ taskRef, taskId, courierId, itemsIn, cashGiven, customerRef }) {
  return db.runTransaction(async (t) => {
    const fresh = await t.get(taskRef);
    if (!fresh.exists) {
      throw new functions.https.HttpsError('not-found', 'task not found');
    }
    const task = fresh.data() || {};
    const v = collectionValidate(task, { courierId, taskId, itemsIn });
    if (v.alreadyCompleted) return { completed: v.alreadyCompleted };
    const customerInTxn = await t.get(customerRef);
    const prevBalance = parseInt(String(customerInTxn.data()?.bonusBalance ?? 0), 10) || 0;
    assertCollectionCash(cashGiven, v.totalValue, prevBalance);
    const entered = itemsIn.map((row) => ({ code: String((row || {}).code || '').trim(), qty: Number((row || {}).qty) }));
    const cur = task.awaitingCustomerConfirm;
    if (cur && cur.step === 'finalize') {
      const key = (rows) => JSON.stringify([...rows].sort((a, b) => String(a.code).localeCompare(String(b.code)) || a.qty - b.qty)
        .map((r) => [r.code, r.qty]));
      const same = key(Array.isArray(cur.items) ? cur.items : []) === key(entered)
        && (parseInt(String(cur.cashGiven ?? 0), 10) || 0) === cashGiven;
      if (!same) {
        throw new functions.https.HttpsError('failed-precondition', 'AWAITING_OTHER_INPUT',
          { reason: 'AWAITING_OTHER_INPUT', code: 'AWAITING_OTHER_INPUT' });
      }
      return { awaiting: true, created: false, task };
    }
    const rq = customerConfirm.requestInTx(t, taskRef, task, {
      step: 'finalize',
      courierId,
      extra: {
        items: entered,
        cashGiven,
        // Faqat KO'RSATISH uchun (server hisoblagan); pul tasdiqda ushbu qatordan EMAS, qayta hisoblanadi.
        display: { totalValue: v.totalValue, lines: v.normalizedItems.map((l) => ({
          code: l.code, label: l.label, unit: l.unit, qty: l.qty, unitPrice: l.unitPrice, lineTotal: l.lineTotal,
        })) },
      },
    });
    return {
      awaiting: true,
      created: rq.created,
      task,
      markerLike: { cashGiven, display: { totalValue: v.totalValue, lines: v.normalizedItems } },
    };
  });
}

const groupThousands = (n) => String(n).replace(/\B(?=(\d{3})+(?!\d))/g, ' ');

customerConfirm.registerHandler('collection', {
  collection: 'collection_tasks',
  phoneField: 'customerPhone',
  customerPhoneOf: (td) => td.customerPhone || td.customerUid || '',
  statusOf: (td) => String(td.status || ''),
  describe: (td, marker) => {
    if (marker.step !== 'finalize' || !COLLECTION_ACTIVE_STATUSES.includes(String(td.status || ''))) return null;
    const d = marker.display;
    const lines = d && Array.isArray(d.lines) ? d.lines : [];
    if (lines.length === 0) return null;
    const units = new Set(lines.map((l) => l.unit));
    const qtySum = Math.round(lines.reduce((a, l) => a + Number(l.qty), 0) * 1000) / 1000;
    return {
      key: 'confirm_collection_finalize',
      params: {
        summary: lines.map((l) => `${l.label}: ${l.qty}${l.unit ? ` ${l.unit}` : ''}`).join(', '),
        amount: groupThousands(d.totalValue),
      },
      details: {
        // Bitta qator — o'sha qator; bir nechta qator va bir xil birlik — yig'indi; aralash birlik — null.
        qty: lines.length === 1 ? lines[0].qty : (units.size === 1 ? qtySum : null),
        unit: units.size === 1 ? String(lines[0].unit || '') : '',
        amount: d.totalValue,
        productLabel: lines.map((l) => l.label).join(', '),
        cashGiven: parseInt(String(marker.cashGiven ?? 0), 10) || 0,
        lines: lines.map((l) => ({ productLabel: l.label, qty: l.qty, unit: l.unit, amount: l.lineTotal })),
      },
    };
  },
  confirm: async (t, { ref, id, od, marker, step }) => {
    const courierId = canonicalUid(String(marker.courierId || ''));
    const itemsIn = Array.isArray(marker.items) ? marker.items : [];
    const cashGiven = parseInt(String(marker.cashGiven ?? 0), 10);
    if (!Number.isFinite(cashGiven) || cashGiven < 0 || itemsIn.length < 1) {
      throw new functions.https.HttpsError('failed-precondition', 'task not active');
    }
    // Pul harakatidan OLDIN hamma narsa qayta tekshiriladi: vazifa holati, egalik,
    // vazifa narxlari (qotgan katalog) va mijoz balansi.
    const v = collectionValidate(od, { courierId, taskId: id, itemsIn });
    if (v.alreadyCompleted) {
      throw new functions.https.HttpsError('failed-precondition', 'task not active');
    }
    const customerRef = await resolveCollectionCustomerRef(od);
    const commit = await collectionCommitInTx(t, {
      taskRef: ref, taskId: id, courierId, customerRef, task: od,
      normalizedItems: v.normalizedItems, totalValue: v.totalValue, cashGiven, confirmStep: step,
    });
    return {
      status: 'completed',
      after: () => collectionAfterCommit({
        taskId: id, customerRef, normalizedItems: v.normalizedItems, totalValue: v.totalValue, cashGiven, commit,
      }),
    };
  },
});

/** Курьер: йиғиб олишни якунлаш — кошелёк кредити + омбор + далолатнома.
 *  Тескари иқтисод: платформа мижозга маҳсулот учун ТЎЛАЙДИ.
 *  Мижоз тасдиғи ёқилган бўлса — `{ ok, awaitingCustomer: true, step: 'finalize' }` (юқоридаги ядро).
 */
exports.courierFinalizeCollection = functions.https.onCall(async (data, context) => {
  try {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Login required');
    }
    // C-8 каби: иккала томон канон (998…) — 9 рақамли `courierPhone` ҳам ишлайди.
    const courierId = canonicalUid(assertCourierPhone(data.courierPhone));
    if (canonicalUid(callerPhone(context)) !== courierId) {
      throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
    }
    // 'finish': vazifa shu kuryerniki ekani pastda (`task.courierId`) tekshiriladi.
    await resolveAuthorizedCourierUid(data.courierPhone, COURIER_AUTH_MODES.finish);

    const taskId = String(data.taskId || '').trim();
    if (!taskId) {
      throw new functions.https.HttpsError('invalid-argument', 'taskId required');
    }
    const itemsIn = Array.isArray(data.items) ? data.items : [];
    if (itemsIn.length < 1 || itemsIn.length > 50) {
      throw new functions.https.HttpsError('invalid-argument', 'items required');
    }
    const cashGiven = parseInt(String(data.cashGiven ?? 0), 10);
    if (!Number.isFinite(cashGiven) || cashGiven < 0) {
      throw new functions.https.HttpsError('invalid-argument', 'cashGiven must be >= 0');
    }

    const taskRef = db.collection('collection_tasks').doc(taskId);
    const taskSnap = await taskRef.get();
    if (!taskSnap.exists) {
      throw new functions.https.HttpsError('not-found', 'task not found');
    }
    const task = taskSnap.data() || {};

    const v = collectionValidate(task, { courierId, taskId, itemsIn });
    if (v.alreadyCompleted) return v.alreadyCompleted;
    const { normalizedItems, totalValue } = v;

    const customerRef = await resolveCollectionCustomerRef(task);

    // Mijoz tasdig'i (D2/D7): yoqilgan bo'lsa kuryer pulni o'zi harakatlantira olmaydi.
    if (await customerConfirm.isGated('collection', task.customerPhone || task.customerUid || '')) {
      const g = await collectionRequestConfirm({ taskRef, taskId, courierId, itemsIn, cashGiven, customerRef });
      if (g.completed) return g.completed;
      await customerConfirm.afterRequest('collection', taskId, 'finalize', g.task, g.markerLike, g.created);
      return customerConfirm.awaitingResponse('finalize');
    }

    const commit = await db.runTransaction((t) => collectionCommitInTx(t, {
      taskRef, taskId, courierId, customerRef, task, normalizedItems, totalValue, cashGiven, confirmStep: '',
    }));
    await collectionAfterCommit({ taskId, customerRef, normalizedItems, totalValue, cashGiven, commit });

    return {
      ok: true,
      V: totalValue,
      cashGiven,
      walletDelta: commit.walletDelta,
      walletCredit: commit.walletCredit,
      withdrawnFromBalance: commit.withdrawnFromBalance,
      newBalance: commit.newBalance,
    };
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('courierFinalizeCollection:', e);
    const msg = e && e.message ? String(e.message) : 'courierFinalizeCollection failed';
    throw new functions.https.HttpsError('internal', msg);
  }
});

/** Админ: чиқариш талабини рад этиш */
exports.rejectPayout = functions.https.onCall(async (data, context) => {
  const { uid: callerUid, role: callerRole } = await requireCallerRole(
    context,
    PAYOUT_DECIDER_ROLES,
    'Finance role required',
  );

  const requestId = String(data.requestId || '');
  if (!requestId) {
    throw new functions.https.HttpsError('invalid-argument', 'requestId required');
  }
  const reason = String(data.reason || '').trim().slice(0, 300);

  // Транзакция: бир вақтда `confirmPayout` баланс ечиб `completed` ёзган
  // бўлса, бу ерда уни `rejected` билан устидан ёзиб юбормаймиз (аввал
  // get → check → update транзакциясиз эди).
  const reqRef = db.collection('payout_requests').doc(requestId);
  await db.runTransaction(async (t) => {
    const reqSnap = await t.get(reqRef);
    if (!reqSnap.exists) {
      throw new functions.https.HttpsError('not-found', 'request not found');
    }
    const req = reqSnap.data() || {};
    if (req.status !== 'pending') {
      throw new functions.https.HttpsError('failed-precondition', 'not pending');
    }
    // Ega 2026-12-07: o'z arizasi bo'yicha qaror taqiq (9/12 alias bilan) — boshqa xodim hal qiladi.
    financeGuards.assertNotSelfOperation(context, req.userPhone, {
      action: 'rejectPayout', extraCallerIds: [callerUid],
    });
    t.update(reqRef, {
      status: 'rejected',
      rejectedAt: admin.firestore.FieldValue.serverTimestamp(),
      rejectedBy: callerUid,
      // Панель шу майдонни кўрсатади (`payout_management_screen.dart`) —
      // аввал CF сабабни ташлаб юборарди.
      ...(reason ? { rejectedReason: reason } : {}),
    });
    // admin_audit — holat o'zgarishi bilan AYNI tranzaksiyada (ega 2026-12-07, 41-band).
    financeGuards.writeAuditInTx(t, {
      action: 'payout_reject', actor: callerUid, actorRole: callerRole,
      target: String(req.userPhone || ''), amount: parseInt(String(req.amount || 0), 10) || 0,
      opId: `payout_reject_${requestId}`, reason, extra: { requestId },
    });
  });

  return { ok: true };
});

/** Админ web: фoydalanuvchi rolini boshqarish (admin ↔ user). */
exports.setUserRoleByAdmin = functions.https.onCall(async (data, context) => {
  const adminPhone = String(data.adminPhone || '');
  const adminUid = await assertAdmin(adminPhone, context);

  const targetRaw = String(data.targetPhone || data.userPhone || '');
  const targetCanon = canonicalUid(targetRaw);
  const targetDigits = digits(targetRaw);
  if (targetDigits.length < 9) {
    throw new functions.https.HttpsError('invalid-argument', 'Telefon raqami noto\'g\'ri');
  }

  const role = String(data.role || 'user').trim();
  const allowedAll = ['user', 'admin', 'finance', 'auditor', 'seller', 'superadmin'];
  if (!allowedAll.includes(role)) {
    throw new functions.https.HttpsError('invalid-argument', 'Rol ruxsat etilmagan');
  }

  if (canonicalUid(adminPhone) === targetCanon && role !== 'admin' && role !== 'superadmin') {
    throw new functions.https.HttpsError(
      'failed-precondition',
      'O\'zingizni adminlikdan olib tashlay olmaysiz',
    );
  }

  // users/{998…} yoki legacy 9 xona — mavjud doc ni top.
  let ref = db.collection('users').doc(targetCanon);
  let snap = await ref.get();
  if (!snap.exists && targetDigits !== targetCanon) {
    ref = db.collection('users').doc(targetDigits);
    snap = await ref.get();
  }
  if (!snap.exists) {
    throw new functions.https.HttpsError(
      'failed-precondition',
      'Bu telefon Firestore\'da yo\'q. Avval ilovada ro\'yxatdan o\'ting.',
    );
  }

  const currentRole = String((snap.data() || {}).role || 'user');
  const adminSnap = await db.collection('users').doc(adminUid).get();
  const adminRole = String((adminSnap.data() || {}).role || 'user');

  // SoD: oddiy admin faqat seller / user; privileged faqat superadmin.
  if (adminRole === 'admin') {
    const allowedByAdmin = ['user', 'seller'];
    if (!allowedByAdmin.includes(role)) {
      throw new functions.https.HttpsError(
          'permission-denied',
          'Admin faqat Sotuvchi (yoki oddiy) rolini beradi',
      );
    }
    const privileged = ['admin', 'superadmin', 'finance', 'auditor'];
    if (privileged.includes(currentRole)) {
      throw new functions.https.HttpsError(
          'permission-denied',
          'Bu foydalanuvchi rolini faqat Super Admin o\'zgartiradi',
      );
    }
  } else if (adminRole !== 'superadmin') {
    throw new functions.https.HttpsError(
        'permission-denied',
        'Rol berish uchun Admin yoki Super Admin kerak',
    );
  }

  if (currentRole === 'superadmin' && adminRole !== 'superadmin') {
    throw new functions.https.HttpsError('permission-denied', 'Superadmin rolini faqat superadmin o\'zgartiradi');
  }
  if (role === 'superadmin' && adminRole !== 'superadmin') {
    throw new functions.https.HttpsError('permission-denied', 'Superadmin berish ruxsati yo\'q');
  }

  // Рол ва audit битта batch'да (D-ALL-6, 41-қоида: аввал audit йўқ эди).
  const batch = db.batch();
  batch.set(ref, {
    role,
    roleUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
    roleUpdatedBy: adminUid,
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  }, { merge: true });
  if (role !== currentRole) {
    batch.set(db.collection('admin_audit').doc(), {
      kind: 'role_change',
      actor: adminUid,
      target: ref.id,
      from: currentRole,
      to: role,
      at: admin.firestore.FieldValue.serverTimestamp(),
    });
  }
  await batch.commit();

  // uid = Firestore doc id (998… yoki legacy 9 xona).
  return { ok: true, uid: ref.id, role };
});

function normalizeDriverTaxiType(type) {
  const t = String(type || '').trim();
  if (t === 'marshrut') return 'marshrut';
  if (t === 'intercity') return 'intercity';
  return 'local';
}

function driverTaxiTypeLabel(type) {
  switch (normalizeDriverTaxiType(type)) {
    case 'marshrut':
      return 'Маршрут такси';
    case 'intercity':
      return 'Шаҳарлараро';
    default:
      return 'Маҳаллий такси';
  }
}

function parseCarModelFromApplication(car) {
  const s = String(car || '').trim();
  if (!s) return '';
  const parts = s.split('·');
  if (parts.length > 1) return parts[0].trim();
  return s;
}

function maxSeatsForCarModel(model) {
  const m = String(model || '').toLowerCase();
  if (m.includes('damas') || m.includes('дамас')) return 6;
  return 4;
}

function buildMarshrutStopsFromRequest(req) {
  const from = String(req.routeFrom || '').trim();
  const to = String(req.routeTo || '').trim();
  const mids = Array.isArray(req.routeStops) ? req.routeStops : [];
  const stops = [];
  if (from) stops.push(from);
  for (const m of mids) {
    const t = String(m || '').trim();
    if (t && !stops.includes(t)) stops.push(t);
  }
  if (to && to !== from && !stops.includes(to)) stops.push(to);
  return stops.length >= 2 ? stops : (from && to ? [from, to] : stops);
}

function routeFieldsFromPayload(data) {
  const from = String(data.routeFrom || '').trim();
  const to = String(data.routeTo || '').trim();
  const stops = Array.isArray(data.routeStops)
    ? data.routeStops.map((s) => String(s || '').trim()).filter(Boolean)
    : [];
  if (!from && !to) return {};
  const label = stops.length === 0
    ? `${from} → ${to}`
    : `${from} → ${stops.join(' → ')} → ${to}`;
  return {
    routeFrom: from,
    routeTo: to,
    ...(stops.length > 0 ? { routeStops: stops } : {}),
    routeLabel: label,
  };
}

/** Admin SDK — haydovchi arizasini tasdiqlash (umumiy). */
async function applyDriverRequestApproval(requestId, req, approvedBy) {
  let userPhone = canonicalUid(req.phone || requestId);
  if (digits(userPhone).length < 9) {
    userPhone = canonicalUid(requestId);
  }
  if (digits(userPhone).length < 9) {
    throw new functions.https.HttpsError(
      'failed-precondition',
      'Telefon raqami topilmadi',
    );
  }

  const taxiType = normalizeDriverTaxiType(req.taxiType);
  const name = String(req.name || '').trim();
  const phoneRaw = String(req.phone || userPhone).trim();
  let car = String(req.car || '').trim();
  let plate = String(req.plate || '').trim();

  const userRef = db.collection('users').doc(userPhone);
  const userSnap = await userRef.get();
  const userData = userSnap.exists ? (userSnap.data() || {}) : {};

  if (!car || !plate) {
    car = car || String(userData.carModel || '').trim();
    plate = plate || String(userData.carPlate || '').trim();
  }

  const batch = db.batch();
  const now = admin.firestore.FieldValue.serverTimestamp();
  const reqRef = db.collection('driver_requests').doc(requestId);

  batch.update(reqRef, {
    status: 'approved',
    approvedAt: now,
    approvedBy,
    approvalMode: approvedBy === 'auto' ? 'auto' : 'admin',
    updatedAt: now,
  });

  const driverRef = db.collection('drivers').doc(userPhone);
  batch.set(
    driverRef,
    {
      name,
      phone: phoneRaw || userPhone,
      car,
      car_model: car,
      car_plate: plate,
      plate,
      taxiType,
      taxiTypes: admin.firestore.FieldValue.arrayUnion(taxiType),
      approved: true,
      approvalStatus: 'approved',
      approvedAt: now,
      approvedBy,
      updatedAt: now,
    },
    { merge: true },
  );

  if (taxiType === 'intercity') {
    batch.set(
      db.collection('intercity_drivers').doc(userPhone),
      {
        name,
        phone: phoneRaw || userPhone,
        phoneDigits: userPhone,
        car,
        plate,
        isActive: true,
        isOnPanel: false,
        updatedAt: now,
      },
      { merge: true },
    );
  }

  if (taxiType === 'marshrut') {
    const carModel = parseCarModelFromApplication(car);
    const stops = buildMarshrutStopsFromRequest(req);
    const userSeats = Number(userData.carSeats) || 0;
    const resolvedSeats = userSeats > 0 ? userSeats : maxSeatsForCarModel(carModel);
    batch.set(
      db.collection('users').doc(userPhone).collection('driverProfiles').doc('marshrut'),
      {
        carModel: car,
        plate: plate.toUpperCase(),
        seats: resolvedSeats,
        stops,
        driverName: name,
        driverPhone: phoneRaw || userPhone,
        startTime: '07:00',
        isActive: true,
        approvedFromApplication: true,
        updatedAt: now,
      },
      { merge: true },
    );
  }

  // `users.role = 'driver'` ЭНДИ ёзилмайди (эга қарори 2026-10-17, «ҳайдовчи
  // роли» 2-босқич): ҳайдовчилик — ҲУҚУҚ (`provider_capabilities`), аудитория
  // ҳам ундан аниқланади (`driver_audience.js`). Эски белги қолдиғини тозалаш —
  // `functions/tools/cleanup_legacy_driver_role.js`.

  if (phoneRaw.length >= 9 || userPhone.length >= 9) {
    const targetPhone = userPhone;
    const notifRef = db.collection('notifications').doc();
    batch.set(notifRef, {
      targetPhone,
      title: '✅ Ҳайдовчи аризангиз тасдиқланди',
      body: `${driverTaxiTypeLabel(taxiType)} бўйича ишга чиқишингиз мумкин.`,
      sent: false,
      type: 'driver_request_approved',
      taxiType,
      requestId,
      createdAt: now,
    });
  }

  await batch.commit();
  return { ok: true, uid: userPhone, taxiType };
}

/** Marshrut haydovchini navbat/reysdan to‘liq chiqarish (Admin revoke). */
async function removeDriverFromMarshrutRoute(userPhone, batch, now, reason) {
  const schedSnap = await db
    .collection('schedules')
    .where('driverId', '==', userPhone)
    .where('taxiType', '==', 'marshrut')
    .where('isActive', '==', true)
    .get();
  for (const doc of schedSnap.docs) {
    batch.update(doc.ref, {
      isActive: false,
      removedFromRouteAt: now,
      updatedAt: now,
    });
  }

  batch.set(
    db.collection('queue').doc(userPhone),
    {
      isActive: false,
      revokedAt: now,
      revokedReason: reason,
      autoPausedReason: admin.firestore.FieldValue.delete(),
      autoPausedAt: admin.firestore.FieldValue.delete(),
      updatedAt: now,
    },
    { merge: true },
  );

  batch.set(
    db.collection('drivers').doc(userPhone),
    {
      isOnline: false,
      isBusy: false,
      isAvailable: false,
      seatsLeft: 0,
      removedFromRouteAt: now,
      updatedAt: now,
    },
    { merge: true },
  );

  batch.set(
    db.collection('users').doc(userPhone).collection('driverProfiles').doc('marshrut'),
    {
      isActive: false,
      revokedAt: now,
      updatedAt: now,
    },
    { merge: true },
  );

  batch.delete(
    db.collection('users').doc(userPhone).collection('marshrut_state').doc('active'),
  );
}

/** Mobil: `driverApprovalMode == auto` — ariza + darhol tasdiq (Admin SDK). */
exports.autoApproveDriverApplication = functions.https.onCall(async (data, context) => {
  const authPhone = context.auth && context.auth.token
    ? String(context.auth.token.phone_number || '').trim()
    : '';
  if (!context.auth || !authPhone) {
    throw new functions.https.HttpsError(
      'unauthenticated',
      'Ариза юбориш учун телефон рақамингизни тасдиқланг',
    );
  }
  const appSnap = await db.collection('settings').doc('app').get();
  const mode = String((appSnap.data() || {}).driverApprovalMode || 'manual');
  if (mode !== 'auto') {
    throw new functions.https.HttpsError(
      'failed-precondition',
      'Avto-tasdiq o‘chirilgan',
    );
  }

  const requestId = canonicalUid(data.uid || data.phone || '');
  if (digits(requestId).length < 12) {
    throw new functions.https.HttpsError('invalid-argument', 'Telefon raqami noto‘g‘ri');
  }

  const taxiType = normalizeDriverTaxiType(data.taxiType);
  if (!['intercity', 'marshrut', 'alone', 'local'].includes(taxiType)) {
    throw new functions.https.HttpsError('invalid-argument', 'taxiType noto‘g‘ri');
  }

  const now = admin.firestore.FieldValue.serverTimestamp();
  const reqRef = db.collection('driver_requests').doc(requestId);
  const existing = await reqRef.get();
  const payload = {
    uid: requestId,
    name: String(data.name || '').trim(),
    phone: String(data.phone || '').trim(),
    car: String(data.car || '').trim(),
    plate: String(data.plate || '').trim(),
    taxiType,
    status: 'pending',
    updatedAt: now,
    ...routeFieldsFromPayload(data),
  };
  if (!existing.exists) {
    payload.createdAt = now;
  } else {
    const prev = existing.data() || {};
    if (prev.status === 'rejected') {
      payload.rejectedAt = admin.firestore.FieldValue.delete();
      payload.rejectedReason = admin.firestore.FieldValue.delete();
      payload.rejectedBy = admin.firestore.FieldValue.delete();
    }
  }
  await reqRef.set(payload, { merge: true });

  const reqSnap = await reqRef.get();
  const req = reqSnap.data() || {};
  const status = String(req.status || 'pending');
  if (status === 'approved') {
    return { ok: true, uid: requestId, taxiType, alreadyApproved: true };
  }
  if (status !== 'pending') {
    throw new functions.https.HttpsError('failed-precondition', 'Ariza pending emas');
  }

  return applyDriverRequestApproval(requestId, req, 'auto');
});

/** Админ: haydovchi arizasini tasdiqlash (Admin SDK batch). */
exports.approveDriverRequest = functions.https.onCall(async (data, context) => {
  const adminPhone = String(data.adminPhone || '');
  const adminUid = await assertAdmin(adminPhone, context);

  const requestId = String(data.requestId || '').trim();
  if (!requestId) {
    throw new functions.https.HttpsError('invalid-argument', 'requestId majburiy');
  }

  const reqRef = db.collection('driver_requests').doc(requestId);
  const reqSnap = await reqRef.get();
  if (!reqSnap.exists) {
    throw new functions.https.HttpsError('not-found', 'Ariza topilmadi');
  }

  const req = reqSnap.data() || {};
  const status = String(req.status || 'pending');
  if (status !== 'pending') {
    throw new functions.https.HttpsError('failed-precondition', 'Ariza pending emas');
  }

  const result = await applyDriverRequestApproval(requestId, req, adminUid);
  return { ...result, warnings: [] };
});

/** Админ: haydovchi arizasini rad etish. */
exports.rejectDriverRequest = functions.https.onCall(async (data, context) => {
  const adminPhone = String(data.adminPhone || '');
  const adminUid = await assertAdmin(adminPhone, context);

  const requestId = String(data.requestId || '').trim();
  const reason = String(data.reason || '').trim();
  if (!requestId) {
    throw new functions.https.HttpsError('invalid-argument', 'requestId majburiy');
  }
  if (!reason) {
    throw new functions.https.HttpsError('invalid-argument', 'Rad etish sababi majburiy');
  }
  if (reason.length > 500) {
    throw new functions.https.HttpsError('invalid-argument', 'Sabab juda uzun');
  }

  const reqRef = db.collection('driver_requests').doc(requestId);
  const reqSnap = await reqRef.get();
  if (!reqSnap.exists) {
    throw new functions.https.HttpsError('not-found', 'Ariza topilmadi');
  }

  const req = reqSnap.data() || {};
  if (String(req.status || 'pending') !== 'pending') {
    throw new functions.https.HttpsError('failed-precondition', 'Ariza pending emas');
  }

  const taxiType = normalizeDriverTaxiType(req.taxiType);
  const phoneRaw = String(req.phone || '').trim();
  let targetPhone = digits(phoneRaw);
  if (targetPhone.length < 9) {
    targetPhone = digits(requestId);
  }

  const batch = db.batch();
  const now = admin.firestore.FieldValue.serverTimestamp();

  batch.update(reqRef, {
    status: 'rejected',
    rejectedAt: now,
    rejectedBy: adminUid,
    rejectedReason: reason,
    updatedAt: now,
  });

  if (targetPhone.length >= 9) {
    batch.set(db.collection('notifications').doc(), {
      targetPhone,
      title: '❌ Ҳайдовчи аризангиз рад этилди',
      body: `${driverTaxiTypeLabel(taxiType)}: ${reason}`,
      sent: false,
      type: 'driver_request_rejected',
      taxiType,
      requestId,
      createdAt: now,
    });
  }

  await batch.commit();
  return { ok: true };
});

/** Админ: tasdiqlangan haydovchini faol bo‘lmaganda ruxsatdan chiqarish. */
exports.revokeDriverApproval = functions.https.onCall(async (data, context) => {
  const adminPhone = String(data.adminPhone || '');
  const adminUid = await assertAdmin(adminPhone, context);

  const requestId = String(data.requestId || '').trim();
  const reason = String(data.reason || '').trim();
  if (!requestId) {
    throw new functions.https.HttpsError('invalid-argument', 'requestId majburiy');
  }
  if (!reason) {
    throw new functions.https.HttpsError('invalid-argument', 'Sabab majburiy');
  }
  if (reason.length > 500) {
    throw new functions.https.HttpsError('invalid-argument', 'Sabab juda uzun');
  }

  const reqRef = db.collection('driver_requests').doc(requestId);
  const reqSnap = await reqRef.get();
  if (!reqSnap.exists) {
    throw new functions.https.HttpsError('not-found', 'Ariza topilmadi');
  }

  const req = reqSnap.data() || {};
  if (String(req.status || '') !== 'approved') {
    throw new functions.https.HttpsError('failed-precondition', 'Ariza tasdiqlangan emas');
  }

  let userPhone = digits(req.phone || '');
  if (userPhone.length < 9) {
    userPhone = digits(requestId);
  }
  if (userPhone.length < 9) {
    throw new functions.https.HttpsError('failed-precondition', 'Telefon raqami topilmadi');
  }

  const taxiType = normalizeDriverTaxiType(req.taxiType);
  const phoneRaw = String(req.phone || userPhone).trim();

  const driverRef = db.collection('drivers').doc(userPhone);
  const driverSnap = await driverRef.get();
  if (driverSnap.exists) {
    const d = driverSnap.data() || {};
    if (taxiType === 'intercity') {
      const icSnap = await db.collection('intercity_drivers').doc(userPhone).get();
      if (icSnap.exists && icSnap.data().isActive === true) {
        throw new functions.https.HttpsError(
          'failed-precondition',
          'Haydovchi hozir faol — avval faolsizlantiring',
        );
      }
    } else if (taxiType !== 'marshrut' && d.isOnline === true) {
      throw new functions.https.HttpsError(
        'failed-precondition',
        'Haydovchi hozir online — avval offline qiling',
      );
    }
  }

  let remainingTypes = [];
  if (driverSnap.exists) {
    const d = driverSnap.data() || {};
    let taxiTypes = Array.isArray(d.taxiTypes) ? d.taxiTypes.map(normalizeDriverTaxiType) : [];
    if (taxiTypes.length === 0 && d.taxiType) {
      taxiTypes = [normalizeDriverTaxiType(d.taxiType)];
    }
    remainingTypes = taxiTypes.filter((t) => t !== taxiType);
  }

  const batch = db.batch();
  const now = admin.firestore.FieldValue.serverTimestamp();

  batch.update(reqRef, {
    status: 'revoked',
    revokedAt: now,
    revokedBy: adminUid,
    revokedReason: reason,
    updatedAt: now,
  });

  if (driverSnap.exists) {
    const driverUpdate = {
      taxiTypes: admin.firestore.FieldValue.arrayRemove(taxiType),
      updatedAt: now,
    };
    if (remainingTypes.length === 0) {
      driverUpdate.approved = false;
      driverUpdate.approvalStatus = 'revoked';
      driverUpdate.isOnline = false;
      driverUpdate.isBusy = false;
      driverUpdate.isAvailable = false;
    } else {
      driverUpdate.taxiType = remainingTypes[0];
    }
    batch.set(driverRef, driverUpdate, { merge: true });
  }

  if (taxiType === 'intercity') {
    batch.set(
      db.collection('intercity_drivers').doc(userPhone),
      {
        isActive: false,
        isOnPanel: false,
        updatedAt: now,
      },
      { merge: true },
    );
  }

  if (taxiType === 'marshrut') {
    await removeDriverFromMarshrutRoute(userPhone, batch, now, reason);
  } else {
    batch.set(
      db.collection('queue').doc(userPhone),
      {
        isActive: false,
        updatedAt: now,
      },
      { merge: true },
    );

    const schedSnap = await db
      .collection('schedules')
      .where('driverId', '==', userPhone)
      .where('taxiType', '==', taxiType)
      .where('isActive', '==', true)
      .get();
    for (const doc of schedSnap.docs) {
      batch.update(doc.ref, { isActive: false, updatedAt: now });
    }
  }

  const userRef = db.collection('users').doc(userPhone);
  const userSnap = await userRef.get();
  if (userSnap.exists && remainingTypes.length === 0) {
    const role = String((userSnap.data() || {}).role || 'user');
    if (role === 'driver') {
      batch.set(
        userRef,
        { role: 'user', updatedAt: now },
        { merge: true },
      );
    }
  }

  batch.set(db.collection('notifications').doc(), {
    targetPhone: userPhone,
    title: '⚠️ Ҳайдовчи tasdiqligi bekor qilindi',
    body: `${driverTaxiTypeLabel(taxiType)}: ${reason}`,
    sent: false,
    type: 'driver_request_revoked',
    taxiType,
    requestId,
    createdAt: now,
  });

  await batch.commit();
  return { ok: true, uid: userPhone, taxiType, remainingTypes };
});

/** Foydalanuvchi: haydovchi rejimidan yo'lovchiga qaytish (tasdiq saqlanadi). */
exports.leaveDriverRole = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError(
      'unauthenticated', 'Auth required');
  }

  const uid = digits(String(data.userPhone || ''));
  if (uid.length < 9) {
    throw new functions.https.HttpsError('invalid-argument', 'userPhone');
  }
  // Фақат ЎЗИ учун (админ аудити, 2026-10-08). Аввал клиент юборган
  // `userPhone`га ишониларди: ҳар қандай сессия (аноним ҳам) истаган
  // одамнинг ролини `user`га тушира (superadmin'ни ҳам — админ панел
  // қулфланарди), ҳайдовчини офлайн қилиб, шаҳарлараро эълонини ёпа оларди.
  const tokenUid = canonicalUid(callerPhone(context));
  if (!tokenUid || tokenUid.length < 12 || canonicalUid(uid) !== tokenUid) {
    throw new functions.https.HttpsError('permission-denied', 'Not your account');
  }
  // Рол фақат `driver` бўлса `user`га тушади — ҳайдовчи ҳужжати бор
  // админ/диспетчер «ҳайдовчи режимидан чиқса» панел ҳуқуқини йўқотмасин.
  const userSnapForRole = await db.collection('users').doc(uid).get();
  const currentRole = String((userSnapForRole.data() || {}).role || '');

  const clientHandledCleanup = data.clientHandledCleanup === true;

  const now = admin.firestore.FieldValue.serverTimestamp();
  const batch = db.batch();

  if (!clientHandledCleanup) {
    // 1. Faol safarlarni bekor qilish (eski APK / fallback — o'rin qaytarish yo'q)
    const activeTrips = await db.collection('trips')
      .where('acceptedDriverId', '==', uid)
      .where('status', '==', 'accepted')
      .where('taxiType', '==', 'marshrut')
      .get();

    for (const trip of activeTrips.docs) {
      batch.update(trip.ref, {
        status: 'cancelled',
        cancelledBy: 'system',
        cancelReason: 'driver_left_mode',
        cancelledAt: now,
      });
    }

    // 2. Faol reyslarni deaktivatsiya
    const activeSched = await db.collection('schedules')
      .where('driverId', '==', uid)
      .where('isActive', '==', true)
      .where('taxiType', '==', 'marshrut')
      .get();

    for (const sched of activeSched.docs) {
      batch.update(sched.ref, {
        isActive: false,
        updatedAt: now,
      });
    }
  }

  // 3. Haydovchini offline
  batch.set(
    db.collection('drivers').doc(uid),
    {
      isOnline: false,
      isBusy: false,
      isAvailable: false,
      updatedAt: now,
    },
    { merge: true },
  );

  // 4. Navbatdan chiqarish
  batch.set(
    db.collection('queue').doc(uid),
    { isActive: false, updatedAt: now },
    { merge: true },
  );

  // 5. Rolni o'zgartirish (faqat haydovchi roli)
  if (currentRole === 'driver') {
    batch.set(
      db.collection('users').doc(uid),
      { role: 'user', updatedAt: now },
      { merge: true },
    );
  }

  batch.set(
    db.collection('intercity_drivers').doc(uid),
    { isActive: false, isOnPanel: false, updatedAt: now },
    { merge: true },
  );

  await batch.commit();

  return { success: true, message: 'Driver mode left successfully' };
});

/**
 * Фойдаланувчи: БИТТА такси турини ўзи бекор қилади (ҳайдовчи панели →
 * «Чиқиш», эга қарори 2026-10-16). `leaveDriverRole` дан фарқи: у «режимдан
 * чиқиш» (ҳуқуқ турларда қолади), бу — шу тур `taxi.taxiTypes` дан олинади,
 * панелда ҳам «Бўлиш» ҳолатига қайтади.
 *
 * Хавфсизлик: фақат ЎЗ ҳисоби (токен телефони); тур фаол/онлайн бўлса ёки
 * қабул қилинган сафар бўлса РАД (`failed-precondition`) — сафар жимгина
 * бекор қилинмайди. Статус (`starter`/`verified`) ТЕГИЛМАЙДИ: у фақат сервер/
 * админники, 4 ойлик бепул давр қайта бошланмайди (D-TAXI-2). Идемпотент:
 * тур аллақачон йўқ бўлса `alreadyLeft`.
 */
exports.leaveDriverType = functions.https.onCall(async (data, context) => {
  const started = Date.now();
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Auth required');
  }
  const uid = canonicalUid(digits(String((data || {}).userPhone || '')));
  if (uid.length < 12) {
    throw new functions.https.HttpsError('invalid-argument', 'userPhone');
  }
  const tokenUid = canonicalUid(callerPhone(context));
  if (!tokenUid || tokenUid.length < 12 || tokenUid !== uid) {
    throw new functions.https.HttpsError('permission-denied', 'Not your account');
  }
  const taxiType = String((data || {}).taxiType || '').trim();
  if (!['intercity', 'local', 'marshrut'].includes(taxiType)) {
    throw new functions.https.HttpsError('invalid-argument', 'taxiType');
  }
  // `local` ≡ `alone` (эски номи): декларацияда ҳар иккиси учраши мумкин.
  const synonyms = taxiType === 'local' ? ['local', 'alone'] : [taxiType];
  const log = (result, extra = {}) => console.log(JSON.stringify({
    module: 'driver_type', action: 'leaveDriverType', result, taxiType,
    userId: uid, durationMs: Date.now() - started, ...extra,
  }));

  const userRef = db.collection('users').doc(uid);
  const userSnap = await userRef.get();
  const userData = userSnap.data() || {};
  const accountId = String(userData.accountId || '');
  const capRef = accountId
    ? db.collection('provider_capabilities').doc(accountId) : null;
  const capSnap = capRef ? await capRef.get() : null;
  const declaredRaw = capSnap && capSnap.exists
    ? ((capSnap.data().taxi || {}).taxiTypes || []).map(String) : [];
  if (!declaredRaw.some((t) => synonyms.includes(t))) {
    log('already_left');
    return {
      ok: true,
      alreadyLeft: true,
      remainingTypes: [...new Set(declaredRaw.map(normalizeDriverTaxiType))],
    };
  }
  const remainingTypes = [...new Set(
    declaredRaw.filter((t) => !synonyms.includes(t)).map(normalizeDriverTaxiType),
  )];

  // ── Фаол ишни ТЕКШИРИШ (жимгина бекор қилмаймиз) ───────────────────
  const drvRef = db.collection('drivers').doc(uid);
  const drvSnap = await drvRef.get();
  const drv = drvSnap.data() || {};
  let busy = false;
  if (taxiType === 'intercity') {
    const ic = await db.collection('intercity_drivers').doc(uid).get();
    busy = !!ic.exists && ic.data().isActive === true;
  } else {
    const t = String(drv.taxiType || '');
    const sameKind = taxiType === 'marshrut'
      ? t === 'marshrut' : (t === 'local' || t === 'alone');
    busy = drv.isOnline === true && sameKind;
    if (!busy) {
      for (const tt of synonyms) {
        const accepted = await db.collection('trips')
          .where('acceptedDriverId', '==', uid)
          .where('status', '==', 'accepted')
          .where('taxiType', '==', tt)
          .limit(1)
          .get();
        if (!accepted.empty) { busy = true; break; }
      }
    }
  }
  if (busy) {
    log('blocked_active');
    throw new functions.https.HttpsError(
      'failed-precondition', 'DRIVER_TYPE_ACTIVE');
  }

  // ── Бир batch: декларация + профил + тур тозалови ──────────────────
  const now = admin.firestore.FieldValue.serverTimestamp();
  const batch = db.batch();
  batch.set(capRef, {
    taxi: {
      taxiTypes: admin.firestore.FieldValue.arrayRemove(...synonyms),
      updatedAt: now,
    },
    updatedAt: now,
  }, { merge: true });

  if (drvSnap.exists) {
    const upd = {
      taxiTypes: admin.firestore.FieldValue.arrayRemove(...synonyms),
      updatedAt: now,
    };
    if (remainingTypes.length > 0) upd.taxiType = remainingTypes[0];
    batch.set(drvRef, upd, { merge: true });
  }

  if (taxiType === 'intercity') {
    batch.set(
      db.collection('intercity_drivers').doc(uid),
      { isActive: false, isOnPanel: false, updatedAt: now },
      { merge: true },
    );
  } else if (taxiType === 'marshrut') {
    await removeDriverFromMarshrutRoute(uid, batch, now, 'driver_left_type');
  } else {
    batch.set(
      db.collection('queue').doc(uid),
      { isActive: false, updatedAt: now },
      { merge: true },
    );
    for (const tt of synonyms) {
      const sched = await db.collection('schedules')
        .where('driverId', '==', uid)
        .where('taxiType', '==', tt)
        .where('isActive', '==', true)
        .get();
      for (const doc of sched.docs) {
        batch.update(doc.ref, { isActive: false, updatedAt: now });
      }
    }
  }

  // Эски `role: 'driver'` белгиси — охирги тур кетса, `user` га (revoke/
  // leaveDriverRole билан бир хил); админ/диспетчер роли тегилмайди.
  if (remainingTypes.length === 0 && String(userData.role || '') === 'driver') {
    batch.set(userRef, { role: 'user', updatedAt: now }, { merge: true });
  }

  await batch.commit();
  log('ok', { remaining: remainingTypes.length });
  return { ok: true, alreadyLeft: false, remainingTypes };
});

async function batchDeleteDocs(docs, stats, key) {
  if (!docs.length) return;
  let batch = db.batch();
  let writes = 0;
  for (const doc of docs) {
    batch.delete(doc.ref);
    writes += 1;
    stats[key] = (stats[key] || 0) + 1;
    if (writes >= 450) {
      await batch.commit();
      batch = db.batch();
      writes = 0;
    }
  }
  if (writes > 0) await batch.commit();
}

async function wipeCollection(colName, stats, key) {
  let total = 0;
  // eslint-disable-next-line no-constant-condition
  while (true) {
    const snap = await db.collection(colName).limit(400).get();
    if (snap.empty) break;
    await batchDeleteDocs(snap.docs, stats, key);
    total += snap.size;
    if (snap.size < 400) break;
  }
  return total;
}

/** Haydovchi hujjatida taksi turi bormi (reset tool — dry-run va ijro uchun bitta qoida). */
function driverDocHasTaxi(d) {
  let types = Array.isArray(d.taxiTypes)
    ? d.taxiTypes.map(normalizeDriverTaxiType)
    : [];
  if (types.length === 0 && d.taxiType) {
    types = [normalizeDriverTaxiType(d.taxiType)];
  }
  const hasTaxi = types.some((t) => ['marshrut', 'intercity', 'local'].includes(t));
  return hasTaxi || !!d.taxiType;
}

/**
 * Admin: marshrut/mahalliy/shaharlararo haydovchi bazasini tozalash — yangi ro'yxatdan o'tish.
 *
 * Ommaviy, qaytarib bo'lmaydigan o'chirish (CLAUDE.md 27/28) — shuning uchun:
 *   - faqat `superadmin` (avval dispatcher ham bosa olardi);
 *   - STANDART `dryRun` — faqat sanaydi, hech narsa yozmaydi; ijro uchun
 *     `dryRun: false` + `confirmText` (admin dialogda o'zi teradi);
 *   - `users.role` faqat `driver` bo'lsa `user`ga tushiriladi (avval
 *     haydovchi hujjati bor admin/dispatcher ham panel huquqini yo'qotardi);
 *   - natija `admin_audit`ga yoziladi (41-band).
 */
exports.adminResetTaxiDriversRegistry = functions.https.onCall(async (data, context) => {
  const actorUid = await requireCallerRoles(
    context, ['superadmin'], 'Faqat superadmin');

  const dryRun = data.dryRun !== false;
  const confirmText = String(data.confirmText || '').trim();
  if (!dryRun && confirmText !== 'RESET_TAXI_DRIVERS') {
    throw new functions.https.HttpsError(
      'invalid-argument',
      'confirmText must be RESET_TAXI_DRIVERS',
    );
  }

  const driversSnapPre = await db.collection('drivers').get();
  const taxiDriverDocs = driversSnapPre.docs.filter((doc) => driverDocHasTaxi(doc.data() || {}));
  const roleOf = new Map();
  for (let i = 0; i < taxiDriverDocs.length; i += 100) {
    const refs = taxiDriverDocs.slice(i, i + 100)
      .map((doc) => db.collection('users').doc(doc.id));
    if (refs.length === 0) continue;
    const snaps = await db.getAll(...refs);
    snaps.forEach((s) => roleOf.set(s.id, s.exists ? String((s.data() || {}).role || '') : ''));
  }

  if (dryRun) {
    const [queueCnt, intercityCnt, schedSnapDry, reqSnapDry] = await Promise.all([
      db.collection('queue').count().get(),
      db.collection('intercity_drivers').count().get(),
      db.collection('schedules')
        .where('taxiType', 'in', ['marshrut', 'intercity', 'local']).get(),
      db.collection('driver_requests').get(),
    ]);
    const reqCount = reqSnapDry.docs.filter((doc) => {
      const t = normalizeDriverTaxiType((doc.data() || {}).taxiType);
      return t === 'marshrut' || t === 'intercity' || t === 'local';
    }).length;
    const keepRoles = {};
    let usersRoleReset = 0;
    for (const doc of taxiDriverDocs) {
      const r = roleOf.get(doc.id) || '';
      if (r === 'driver') usersRoleReset += 1;
      else if (r) keepRoles[r] = (keepRoles[r] || 0) + 1;
    }
    return {
      ok: true,
      dryRun: true,
      stats: {
        queueDeleted: queueCnt.data().count,
        intercityDriversDeleted: intercityCnt.data().count,
        schedulesDeleted: schedSnapDry.size,
        driverRequestsDeleted: reqCount,
        driversReset: taxiDriverDocs.length,
        usersRoleReset,
        usersRoleKept: keepRoles,
      },
    };
  }

  const stats = {};
  const now = admin.firestore.FieldValue.serverTimestamp();

  stats.queueDeleted = await wipeCollection('queue', stats, 'queueDeleted');
  stats.intercityDriversDeleted = await wipeCollection(
    'intercity_drivers',
    stats,
    'intercityDriversDeleted',
  );

  const schedSnap = await db
    .collection('schedules')
    .where('taxiType', 'in', ['marshrut', 'intercity', 'local'])
    .get();
  let batch = db.batch();
  let writes = 0;
  for (const doc of schedSnap.docs) {
    batch.delete(doc.ref);
    writes += 1;
    stats.schedulesDeleted = (stats.schedulesDeleted || 0) + 1;
    if (writes >= 450) {
      await batch.commit();
      batch = db.batch();
      writes = 0;
    }
  }
  if (writes > 0) await batch.commit();

  const reqSnap = await db.collection('driver_requests').get();
  writes = 0;
  batch = db.batch();
  for (const doc of reqSnap.docs) {
    const t = normalizeDriverTaxiType((doc.data() || {}).taxiType);
    if (t !== 'marshrut' && t !== 'intercity' && t !== 'local') continue;
    batch.delete(doc.ref);
    writes += 1;
    stats.driverRequestsDeleted = (stats.driverRequestsDeleted || 0) + 1;
    if (writes >= 450) {
      await batch.commit();
      batch = db.batch();
      writes = 0;
    }
  }
  if (writes > 0) await batch.commit();

  writes = 0;
  batch = db.batch();
  for (const doc of taxiDriverDocs) {
    batch.set(
      doc.ref,
      {
        approved: false,
        approvalStatus: 'reset',
        isOnline: false,
        isBusy: false,
        isAvailable: false,
        taxiTypes: [],
        removedFromRegistryAt: now,
        updatedAt: now,
      },
      { merge: true },
    );
    writes += 1;
    stats.driversReset = (stats.driversReset || 0) + 1;

    batch.delete(
      db.collection('users').doc(doc.id).collection('driverProfiles').doc('marshrut'),
    );
    batch.delete(
      db.collection('users').doc(doc.id).collection('marshrut_state').doc('active'),
    );
    writes += 2;
    // Faqat haydovchi roli tushiriladi — admin/dispatcher/finance/... tegilmaydi.
    if (roleOf.get(doc.id) === 'driver') {
      batch.set(
        db.collection('users').doc(doc.id),
        { role: 'user', updatedAt: now },
        { merge: true },
      );
      writes += 1;
      stats.usersRoleReset = (stats.usersRoleReset || 0) + 1;
    }

    if (writes >= 400) {
      await batch.commit();
      batch = db.batch();
      writes = 0;
    }
  }
  if (writes > 0) await batch.commit();

  await db.collection('admin_audit').add({
    kind: 'taxi_registry_reset',
    actor: actorUid,
    stats,
    at: now,
  });
  console.log(JSON.stringify({
    action: 'adminResetTaxiDriversRegistry', result: 'ok', userId: actorUid, stats,
  }));

  return { ok: true, dryRun: false, stats };
});

// Admin audit P1 (ega 2026-12-07): `bootstrapAdminUser` (autentifikatsiyasiz, statik sir bilan istalgan
// raqamga `role: admin` yozardi — orqa eshik) manbadan OLIB TASHLANDI; jonli nusxa 2026-12-07 o'chirilgan.
// Qayta qo'shmang: admin/imtiyozli rol faqat `setUserRoleByAdmin` orqali (imtiyozli rolni faqat superadmin beradi).
// Regressiya: test/legacy_money_retired_cf.test.js (REMOVED ro'yxati).

/** Operator chat javobi — admin role + Admin SDK (client Firestore rules bypass). */
exports.sendSupportChatReply = functions.https.onCall(async (data, context) => {
  const adminPhone = String(data.adminPhone || '').trim();
  await assertAdmin(adminPhone, context);
  const chatId = digits(data.chatId || '');
  const text = String(data.text || '').trim();
  if (chatId.length < 9 || !text) {
    throw new functions.https.HttpsError(
      'invalid-argument',
      'chatId ва матн мажбурий',
    );
  }
  if (text.length > 4000) {
    throw new functions.https.HttpsError('invalid-argument', 'Матн узун');
  }
  // Қўлда ёзилган жавоб — push + homeBadgePersonal керак (systemOrder эмас).
  await appendSystemSupportChatMessage(chatId, text, { systemOrder: false });
  return { ok: true };
});

// ════════════════════════════════════════════════════════════════
// ҲАР КУНИ СОАТ 20:00 (Asia/Tashkent) — DAILY REPORT
// ════════════════════════════════════════════════════════════════

function _todayKey(now) {
  const y = now.getFullYear();
  const m = String(now.getMonth() + 1).padStart(2, '0');
  const d = String(now.getDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

function _startOfDay(d) {
  return new Date(d.getFullYear(), d.getMonth(), d.getDate(), 0, 0, 0, 0);
}

function _bucketCount(map, key) {
  map[key] = (map[key] || 0) + 1;
}

async function _buildDailyReport(now) {
  const today0 = _startOfDay(now);
  const tomorrow = new Date(today0.getTime() + 24 * 3600 * 1000);
  const week0 = new Date(today0.getTime() - 7 * 24 * 3600 * 1000);
  const month0 = new Date(today0.getTime() - 30 * 24 * 3600 * 1000);

  const [
    usersAgg, newUsersAgg, activeUsersAgg, blockedAgg,
    driversSnap, ordersTodaySnap, tripsTodaySnap,
    ordersMonthSnap, tripsMonthSnap, payoutsSnap,
  ] = await Promise.all([
    db.collection('users').count().get(),
    db.collection('users')
      .where('createdAt', '>=', today0).count().get(),
    db.collection('users')
      .where('lastActiveAt', '>=', today0).count().get(),
    db.collection('users')
      .where('blockedUntil', '>', now).count().get(),
    db.collection('drivers').get(),
    db.collection('orders')
      .where('createdAt', '>=', today0).get(),
    db.collection('trips')
      .where('createdAt', '>=', today0).get(),
    db.collection('orders')
      .where('createdAt', '>=', month0).get(),
    db.collection('trips')
      .where('createdAt', '>=', month0)
      .where('status', '==', 'completed').get(),
    db.collection('payout_requests')
      .where('status', '==', 'pending').get(),
  ]);

  // Drivers
  let onlineDrivers = 0;
  const activeDriversToday = new Set();
  for (const doc of driversSnap.docs) {
    if (doc.data().isOnline === true) onlineDrivers++;
  }

  // Orders bugun
  const ordersByStatus = {};
  const ordersByType = {};
  const rejectReasons = {};
  const productCounts = {};
  let todayOrdersRevenue = 0;
  let todayCashChange = 0;
  let sumOrderValue = 0;
  let countOrders = 0;
  const hourlyHeat = new Array(24).fill(0);
  for (const doc of ordersTodaySnap.docs) {
    const d = doc.data();
    const status = d.status || 'new';
    const type = d.type || 'bread';
    _bucketCount(ordersByStatus, status);
    _bucketCount(ordersByType, type);
    if (status === 'rejected') {
      _bucketCount(rejectReasons, d.rejectReason || 'Кўрсатилмаган');
    }
    const total = Number(d.total || 0);
    const cashPaid = Number(d.cashPaid || 0);
    if (status !== 'rejected' && status !== 'cancelled') {
      todayOrdersRevenue += total;
      sumOrderValue += total;
      countOrders++;
    }
    if (cashPaid > total) todayCashChange += (cashPaid - total);
    const created = d.createdAt ? d.createdAt.toDate() : null;
    if (created) hourlyHeat[created.getHours()]++;
    if (Array.isArray(d.items)) {
      for (const it of d.items) {
        if (it && it.name) {
          const q = Number(it.count || 1);
          productCounts[it.name] = (productCounts[it.name] || 0) + q;
        }
      }
    }
  }

  // Trips bugun
  const tripsByStatus = {};
  const tripsByTaxiType = {};
  const routeCounts = {};
  let todayTripsRevenue = 0;
  let sumTripValue = 0;
  let countTrips = 0;
  const driverTripCounts = {};
  for (const doc of tripsTodaySnap.docs) {
    const d = doc.data();
    const status = d.status || 'searching';
    const type = d.taxiType || 'alone';
    _bucketCount(tripsByStatus, status);
    _bucketCount(tripsByTaxiType, type);
    const fare = Number(d.fare || 0);
    const cashPaid = Number(d.cashPaid || 0);
    if (status === 'completed') {
      todayTripsRevenue += fare;
      sumTripValue += fare;
      countTrips++;
      const did = d.acceptedDriverId || '';
      if (did) {
        driverTripCounts[did] = (driverTripCounts[did] || 0) + 1;
        activeDriversToday.add(did);
      }
    }
    if (cashPaid > fare) todayCashChange += (cashPaid - fare);
    const created = d.createdAt ? d.createdAt.toDate() : null;
    if (created) hourlyHeat[created.getHours()]++;
    const from = d.from || d.fromAddr || d.pickupMfy || '';
    const to = d.to || d.toAddr || d.dropoffMfy || '';
    if (from && to) {
      const route = `${from} → ${to}`;
      routeCounts[route] = (routeCounts[route] || 0) + 1;
    }
  }

  // Ой давомида тушум
  let monthRevenue = 0;
  let weekRevenue = 0;
  const byModule = {};
  for (const doc of ordersMonthSnap.docs) {
    const d = doc.data();
    const status = d.status || 'new';
    if (status === 'rejected' || status === 'cancelled') continue;
    const total = Number(d.total || 0);
    const created = d.createdAt ? d.createdAt.toDate() : null;
    if (!created) continue;
    monthRevenue += total;
    if (created >= week0) weekRevenue += total;
    const m = `module_${d.type || 'bread'}`;
    byModule[m] = (byModule[m] || 0) + total;
  }
  for (const doc of tripsMonthSnap.docs) {
    const d = doc.data();
    const fare = Number(d.fare || 0);
    const completed = d.completedAt ? d.completedAt.toDate() : null;
    if (!completed) continue;
    monthRevenue += fare;
    if (completed >= week0) weekRevenue += fare;
    const m = `taxi_${d.taxiType || 'alone'}`;
    byModule[m] = (byModule[m] || 0) + fare;
  }

  // Peak hour
  let peakHour = 0;
  let peakHourValue = -1;
  for (let h = 0; h < 24; h++) {
    if (hourlyHeat[h] > peakHourValue) {
      peakHourValue = hourlyHeat[h];
      peakHour = h;
    }
  }

  // Bekor qilish %
  const totalCancellable =
    ordersTodaySnap.docs.length + tripsTodaySnap.docs.length;
  const cancelled =
    (ordersByStatus.rejected || 0) + (ordersByStatus.cancelled || 0) +
    (tripsByStatus.cancelled || 0);
  const cancellationRate =
    totalCancellable === 0 ? 0 : (cancelled / totalCancellable * 100);

  // Wallet balanslar
  const usersSnap = await db.collection('users').get();
  let totalWalletBalance = 0;
  for (const doc of usersSnap.docs) {
    const b = Number(doc.data().walletBalance || 0);
    if (b > 0) totalWalletBalance += b;
  }
  let pendingPayoutsAmount = 0;
  for (const doc of payoutsSnap.docs) {
    pendingPayoutsAmount += Number(doc.data().amount || 0);
  }

  // Top entries
  const topByCount = (map) =>
    Object.entries(map).sort((a, b) => b[1] - a[1]).slice(0, 5)
      .map(([k, v]) => ({ label: k, value: v }));

  // Driver names учун map
  const driverNames = {};
  for (const doc of driversSnap.docs) {
    driverNames[doc.id] = doc.data().name || '';
  }
  const topDrivers = Object.entries(driverTripCounts)
    .sort((a, b) => b[1] - a[1]).slice(0, 5)
    .map(([k, v]) => ({ label: driverNames[k] || k, value: v }));

  const notes = [];
  if (cancellationRate > 20) {
    notes.push(`⚠️ Бекор қилиш % юқори: ${cancellationRate.toFixed(1)}%`);
  }
  if (payoutsSnap.docs.length > 0) {
    notes.push(`💰 ${payoutsSnap.docs.length} та кутаётган payout: ${pendingPayoutsAmount} сўм`);
  }
  if ((blockedAgg.data().count || 0) > 5) {
    notes.push(`🚫 ${blockedAgg.data().count} та фойдаланувчи блокда`);
  }

  return {
    dateKey: _todayKey(now),
    generatedAt: admin.firestore.FieldValue.serverTimestamp(),
    totalUsers: usersAgg.data().count || 0,
    newUsersToday: newUsersAgg.data().count || 0,
    activeUsersToday: activeUsersAgg.data().count || 0,
    totalDrivers: driversSnap.docs.length,
    onlineDriversNow: onlineDrivers,
    activeDriversToday: activeDriversToday.size,
    todayOrdersTotal: ordersTodaySnap.docs.length,
    todayOrdersByStatus: ordersByStatus,
    todayOrdersByType: ordersByType,
    todayRejectReasons: rejectReasons,
    todayTripsTotal: tripsTodaySnap.docs.length,
    todayTripsByStatus: tripsByStatus,
    todayTripsByTaxiType: tripsByTaxiType,
    todayRevenue: todayOrdersRevenue + todayTripsRevenue,
    todayRevenueByModule: byModule,
    todayCashChange,
    weekRevenue,
    monthRevenue,
    peakHour,
    cancellationRate,
    avgOrderValue: countOrders === 0 ? 0 : sumOrderValue / countOrders,
    avgTripValue: countTrips === 0 ? 0 : sumTripValue / countTrips,
    totalWalletBalance,
    pendingPayouts: payoutsSnap.docs.length,
    pendingPayoutsAmount,
    blockedUsers: blockedAgg.data().count || 0,
    topProducts: topByCount(productCounts),
    topRoutes: topByCount(routeCounts),
    topDrivers,
    notes,
  };
}

async function _notifyAdmins(report) {
  // Барча админларга FCM юбориш
  const adminsSnap = await db.collection('users')
    .where('role', '==', 'admin').get();
  // { token, refs } — ўлик токенни тозалаш учун (эга 2026-12-14).
  const targets = adminsSnap.docs
    .map(d => ({ token: d.data().fcmToken, refs: [d.ref] }))
    .filter(({ token: t }) => t && String(t).length > 0);

  if (targets.length === 0) return;

  const title = '📊 Кундалик ҳисобот тайёр';
  const body = `${report.todayOrdersTotal} буюртма · ${report.todayTripsTotal} сафар · ${report.todayRevenue.toLocaleString()} сўм`;

  const messages = targets.map(({ token }) => ({
    token,
    notification: { title, body },
    data: {
      type: 'daily_report',
      dateKey: String(report.dateKey),
    },
  }));

  try {
    await fcmCleanup.afterSendEach(await admin.messaging().sendEach(messages), targets, { source: 'dailyReportAdmins' });
  } catch (e) {
    console.warn('Daily report notify failed:', e?.message);
  }
}

/// Ҳар куни Asia/Tashkent соат 20:00 да ишга тушади.
exports.dailyReport20 = functions.runWith(fnCaps.scheduler()).pubsub
  .schedule('0 20 * * *')
  .timeZone('Asia/Tashkent')
  .onRun(async () => {
    const now = new Date();
    const report = await _buildDailyReport(now);
    await db.collection('daily_reports').doc(report.dateKey).set(report);
    await _notifyAdmins(report);
    return null;
  });

/// Қўлда ишга тушириш — админдан callable.
exports.generateDailyReportNow = functions.https.onCall(async (data, context) => {
  const adminPhone = String(data.adminPhone || '');
  await assertAdmin(adminPhone, context);
  const now = new Date();
  const report = await _buildDailyReport(now);
  await db.collection('daily_reports').doc(report.dateKey).set(report);
  await _notifyAdmins(report);
  return { ok: true, dateKey: report.dateKey };
});

// ════════════════════════════════════════════════════════════════
// ҲАР КУНИ СОАТ 00:00 (Asia/Tashkent) — INVENTORY DAILY RESET
// ════════════════════════════════════════════════════════════════

async function _resetCollectionSoldToday(colName) {
  const col = db.collection(colName);
  const snap = await col.where('soldToday', '>', 0).get();
  if (snap.empty) return 0;
  let batch = db.batch();
  let count = 0;
  let writes = 0;
  for (const doc of snap.docs) {
    batch.update(doc.ref, { soldToday: 0 });
    writes++;
    count++;
    if (writes >= 450) {
      await batch.commit();
      batch = db.batch();
      writes = 0;
    }
  }
  if (writes > 0) await batch.commit();
  return count;
}

/// Ҳар кун ярим тунда soldToday нулга; ochiq unpaid buyurtma rezervini qayta qo‘yadi.
exports.resetDailySoldStock = functions.runWith(fnCaps.scheduler()).pubsub
  .schedule('0 0 * * *')
  .timeZone('Asia/Tashkent')
  .onRun(async () => {
    const reserved = await aggregateOpenOrderStockReservations();
    // `food_inventory` — «Овқат» модули олиб ташланди (2026-10-11).
    const [bread, extras, platform] = await Promise.all([
      _resetCollectionSoldToday('bread_products'),
      _resetCollectionSoldToday('extra_products'),
      _resetCollectionSoldToday('platform_products'),
    ]);
    const reapplied = await applyStockReservations(reserved);
    console.log(
      `Daily stock reset: bread=${bread}, extras=${extras}, platform=${platform}, reapplied=${reapplied}`);
    return null;
  });

/// Қўлда ишга тушириш — админдан callable (test/recovery учун).
exports.resetSoldStockNow = functions.https.onCall(async (data, context) => {
  const adminPhone = String(data.adminPhone || '');
  await assertAdmin(adminPhone, context);
  const reserved = await aggregateOpenOrderStockReservations();
  const [bread, extras, platform] = await Promise.all([
    _resetCollectionSoldToday('bread_products'),
    _resetCollectionSoldToday('extra_products'),
    _resetCollectionSoldToday('platform_products'),
  ]);
  const reapplied = await applyStockReservations(reserved);
  return {
    ok: true, bread, extras, platform, reapplied,
    reservedKeys: Object.keys(reserved).length,
  };
});

/// Admin: BITTA mahsulotning «сотилган»ини nolga — ochiq to'lanmagan buyurtma
/// rezervi saqlanadi (kunlik reset bilan bir xil qoida). Avval admin ekrani
/// klientdan `soldToday: 0` yozardi: ochiq buyurtmalar rezervi yo'qolib,
/// qoldiq ortiqcha ko'rinar va ombor ortiqcha sotilardi (admin auditi O-8).
/// Tranzaksiya mahsulot hujjatini o'qiydi — parallel buyurtma yaratish/bekor
/// qilish (ular ham shu hujjatga yozadi) to'qnashib qayta uriniladi.
exports.adminResetItemSoldToday = functions.https.onCall(async (data, context) => {
  await assertAdmin(String(data.adminPhone || ''), context);
  const col = inventoryCollectionForDecrementKind(String(data.kind || ''));
  const id = String(data.id || '').trim();
  if (!id || id.includes('/')) {
    throw new functions.https.HttpsError('invalid-argument', 'id kerak');
  }
  const ref = db.collection(col).doc(id);
  const key = `${col}__${id}`;
  const result = await db.runTransaction(async (t) => {
    const snap = await t.get(ref);
    // Hujjat yo'q — sotilgan ham yo'q (buyurtma rezervi hujjatni yaratadi).
    if (!snap.exists) return { before: 0, reserved: 0, written: false };
    const orders = await t.get(openUnpaidOrdersQuery());
    const reserved = Number(stockReservationsFromOrderDocs(orders.docs)[key]) || 0;
    const before = Number((snap.data() || {}).soldToday) || 0;
    t.update(ref, { soldToday: reserved });
    return { before, reserved, written: true };
  });
  console.log(JSON.stringify({
    action: 'adminResetItemSoldToday', col, id, ...result,
  }));
  return { ok: true, soldToday: result.reserved, before: result.before };
});

// ─── P1-2: Heartbeat crash cleanup (drivers + couriers) ───────────────────────
exports.cleanupStaleDrivers = fnCaps.schedule(functions.runWith(fnCaps.scheduler()).pubsub, 'every 2 minutes')
  .onRun(async () => {
    const cutoff = admin.firestore.Timestamp.fromMillis(
      Date.now() - 2 * 60 * 1000,
    );
    const [driversSnap, couriersSnap] = await Promise.all([
      db.collection('drivers')
        .where('isOnline', '==', true)
        .where('updatedAt', '<', cutoff)
        .get(),
      db.collection('couriers')
        .where('isOnline', '==', true)
        .where('updatedAt', '<', cutoff)
        .get(),
    ]);

    const allDocs = [...driversSnap.docs, ...couriersSnap.docs];
    if (allDocs.length === 0) return null;

    let batch = db.batch();
    let writes = 0;
    for (const doc of allDocs) {
      batch.update(doc.ref, {
        isOnline: false,
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      writes++;
      if (doc.ref.parent.id === 'drivers') {
        const queueRef = db.collection('queue').doc(doc.id);
        batch.set(
          queueRef,
          {
            isActive: false,
            updatedAt: admin.firestore.FieldValue.serverTimestamp(),
          },
          { merge: true },
        );
        writes++;
      }
      if (writes >= 450) {
        await batch.commit();
        batch = db.batch();
        writes = 0;
      }
    }
    if (writes > 0) await batch.commit();
    console.log(
      `cleanupStaleDrivers: drivers=${driversSnap.size}, couriers=${couriersSnap.size}`,
    );
    return null;
  });

// ─── Intercity / umumiy notifications → server FCM (ilova o'chiq bo'lsa ham) ─
/** [resolveFcmToken] қарайдиган ID шакллари (тартиб муҳим). */
function fcmTokenLookupIds(targetPhone) {
  const d = digits(targetPhone);
  if (!d || d.length < 9) return [];
  const tryIds = [d];
  if (d.length === 9) tryIds.push('998' + d);
  if (d.startsWith('998') && d.length === 12) tryIds.push(d.slice(3));
  return tryIds;
}

/** [resolveFcmToken] ўқийдиган ҳужжатлар — ўлик токенни тозалаш учун (эга 2026-12-14). */
function fcmTokenRefsForPhone(targetPhone) {
  return fcmTokenLookupIds(targetPhone).flatMap((id) => [
    db.collection('users').doc(id), db.collection('drivers').doc(id),
  ]);
}

async function resolveFcmToken(targetPhone) {
  const tryIds = fcmTokenLookupIds(targetPhone);
  for (const uid of tryIds) {
    const userDoc = await db.collection('users').doc(uid).get();
    const t = userDoc.data()?.fcmToken;
    if (t) return t;
    const driverDoc = await db.collection('drivers').doc(uid).get();
    const dt = driverDoc.data()?.fcmToken;
    if (dt) return dt;
  }
  return '';
}

/** Йўловчига — `intercity_drivers.seats` ўзгарганда (барча актив бронлар). */
function buildIntercitySeatsChangeMessage(oldSeats, newSeats, seatCapacity, driverName) {
  const cap = seatCapacity > 0 ? seatCapacity : Math.max(oldSeats, newSeats);
  const name = driverName || 'Ҳайдовчи';
  if (newSeats > oldSeats) {
    const added = newSeats - oldSeats;
    return {
      title: '💺 Яна бўш ўрин пайдо бўлди',
      body: `${name}: рейсингизда яна ${added} та бўш ўрин (${newSeats}/${cap}). Дўстингизни таклиф қилинг!`,
      type: 'intercity_seats_update',
    };
  }
  if (newSeats <= 0) {
    return {
      title: '⏳ Рейс тўлди',
      body: `${name}: барча ўринлар банд. Ҳайдовчи билан боғланинг.`,
      type: 'intercity_seats_update',
    };
  }
  if (newSeats === 1) {
    return {
      title: '⏳ Рейс деярли тўлди',
      body: `${name}: фақат 1 та бўш ўрин қолди (1/${cap}).`,
      type: 'intercity_seats_update',
    };
  }
  return {
    title: '💺 Бўш ўрин янгиланди',
    body: `${name}: ҳозир ${newSeats}/${cap} бўш ўрин қолди.`,
    type: 'intercity_seats_update',
  };
}

async function updateDriverGenderStats(driverId) {
  try {
    const snap = await db.collection('intercity_bookings')
        .where('driverId', '==', driverId)
        .where('status', 'in', ['pending', 'confirmed'])
        .get();

    let maleCount   = 0;
    let femaleCount = 0;

    snap.docs.forEach(doc => {
      const d = doc.data();
      const count = d.passengers ?? 1;
      if (d.userGender === 'male')   maleCount   += count;
      if (d.userGender === 'female') femaleCount += count;
    });

    // Йўловчилар аниқ ёши (эга 2026-12-19) — ўша фаол бронлардан, ўша ёзувда. Тўлиқ қайта санаш:
    // бекор/якун/муддат ўтса чиқади, trigger retry икки марта санамайди. Сана йўқ / эски бронь
    // (`userAge` йўқ) санамайди. Бу майдонларни клиент ёза олмайди (rules — фақат сервер).
    const passengerAges = intercityAge.aggregatePassengerAges(
        snap.docs.map((doc) => doc.data()));

    await db.collection('intercity_drivers')
        .doc(driverId)
        .update({
          maleCount,
          femaleCount,
          passengerAges,
          genderUpdatedAt:
              admin.firestore.FieldValue.serverTimestamp(),
        });
  } catch (e) {
    console.error('updateDriverGenderStats error:', e);
  }
}

async function notifyIntercityPassengersSeatsChanged(driverId, oldSeats, newSeats, driverData) {
  if (oldSeats === newSeats) return;
  const driverName = String(driverData.name || 'Ҳайдовчи');
  const seatCapacity = Number(driverData.seatCapacity) || newSeats;
  const msg = buildIntercitySeatsChangeMessage(oldSeats, newSeats, seatCapacity, driverName);

  const bookingsSnap = await db.collection('intercity_bookings')
    .where('driverId', '==', driverId)
    .where('status', 'in', ['pending', 'confirmed'])
    .get();

  const notified = new Set();
  let batch = db.batch();
  let writes = 0;

  for (const doc of bookingsSnap.docs) {
    const b = doc.data();
    const phone = digits(b.userPhone || '');
    if (phone.length < 9 || notified.has(phone)) continue;
    notified.add(phone);

    const notifRef = db.collection('notifications').doc();
    batch.set(notifRef, {
      targetPhone: phone,
      title: msg.title,
      body: msg.body,
      sent: false,
      type: msg.type,
      bookingId: doc.id,
      driverId,
      seatsLeft: newSeats,
      seatCapacity,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    writes++;
    if (writes >= 450) {
      await batch.commit();
      batch = db.batch();
      writes = 0;
    }
  }
  if (writes > 0) await batch.commit();
}

exports.onIntercityDriverUpdate = functions.runWith(fnCaps.trigger()).firestore
  .document('intercity_drivers/{driverId}')
  .onUpdate(async (change) => {
    const before = change.before.data() || {};
    const after = change.after.data() || {};
    const oldSeats = Number(before.seats);
    const newSeats = Number(after.seats);
    if (!Number.isFinite(oldSeats) || !Number.isFinite(newSeats)) return;
    if (oldSeats === newSeats) return;
    await notifyIntercityPassengersSeatsChanged(
      change.after.id,
      oldSeats,
      newSeats,
      after,
    );
  });

// createBooking — client transaction; gender stats sync on new booking
exports.onIntercityBookingCreated = functions.runWith(fnCaps.trigger()).firestore
  .document('intercity_bookings/{bookingId}')
  .onCreate(async (snap) => {
    const driverId = snap.data()?.driverId;
    if (driverId) await updateDriverGenderStats(driverId);
    return null;
  });

// cancelBooking / acceptBooking — status → cancelled or pending → confirmed
exports.onIntercityBookingUpdated = functions.runWith(fnCaps.trigger()).firestore
  .document('intercity_bookings/{bookingId}')
  .onUpdate(async (change) => {
    const before = change.before.data() || {};
    const after = change.after.data() || {};
    const beforeStatus = String(before.status || '');
    const afterStatus = String(after.status || '');
    const driverId = after.driverId || before.driverId;
    if (!driverId) return null;

    const statusChanged = beforeStatus !== afterStatus;
    const profileChanged =
      before.userGender !== after.userGender ||
      before.passengers !== after.passengers;

    if (statusChanged || profileChanged) {
      await updateDriverGenderStats(driverId);
    }
    return null;
  });

exports.onIntercityBookingCancelled = functions.runWith(fnCaps.trigger()).firestore
    .document('intercity_bookings/{bookingId}')
    .onUpdate(async (change, context) => {
      const before = change.before.data() || {};
      const after = change.after.data() || {};

      if (after.status !== 'cancelled') return null;
      if (before.status === 'cancelled') return null;

      const userPhone = after.userPhone ?? '';

      try {
        // Seat restore handled by client transaction.
        // CF only cleans up passenger lock (admin SDK).
        const userKey = userPhone.replace(/\D/g, '');
        if (userKey) {
          const lockRef = db
              .collection('intercity_passenger_locks')
              .doc(userKey);
          const lock = await lockRef.get();
          if (lock.exists &&
              lock.data()?.bookingId === context.params.bookingId) {
            await lockRef.delete();
          }
        }

        console.log(
            `onIntercityBookingCancelled: cleaned lock for booking ` +
            `${context.params.bookingId}`,
        );
      } catch (e) {
        console.error('onIntercityBookingCancelled error:', e);
      }
      return null;
    });

// ═══════════════════════════════════════════════════════════════════
// INTERCITY — o'rin (seats) mutatsiyasi va bron yaratish SERVER tomonda
// (Admin SDK). 2026-09-24 QA: `intercityDriverSeatBookingPatch()` rules
// funksiyasi faqat o'zgargan maydon NOMLARINI tekshirardi — qiymatni
// yoki egalikni emas, shuning uchun istalgan (hatto anonim) klient
// `intercity_drivers/{id}.seats` ni 0 ga (sabotaj) yoki katta songa
// (overbooking) yozib qo'ya olardi. Shuningdek bron `create` qoidasi
// `status: 'confirmed'` ga ruxsat berardi — yo'lovchi haydovchi
// tasdig'ini aylanib o'ta olardi.
//
// Yechim: seat kamaytirish/qaytarish va bron yaratish faqat shu
// callable'lar orqali; firestore.rules client uchun ikkalasini ham
// bloklaydi (EV `payAndCreateEvStation` bilan bir xil naqsh).
// ═══════════════════════════════════════════════════════════════════

/** phoneDocIdsMatch (rules) ning JS ko'zgusi — 9 xonali/998 shakllari. */
function intercityPhoneMatch(a, b) {
  const x = digits(a);
  const y = digits(b);
  if (!x || !y) return false;
  if (x === y) return true;
  if (y.length === 9 && x === `998${y}`) return true;
  if (x.length === 9 && y === `998${x}`) return true;
  return false;
}

function intercityRouteText(driver, fallback) {
  const d = driver || {};
  const label = String(d.routeLabel || '').trim();
  if (label) return label;
  const from = String(d.from || (fallback && fallback.fromCity) || '').trim();
  const to = String(d.to || (fallback && fallback.toCity) || '').trim();
  if (from && to) return `${from} → ${to}`;
  return to || from || 'Йўналиш';
}

async function intercityCallerIsAdmin(caller) {
  const uid = canonicalUid(caller);
  if (!uid) return false;
  try {
    const snap = await db.collection('users').doc(uid).get();
    const role = (snap.data() || {}).role || 'user';
    return ADMIN_PANEL_ROLES.includes(role); // такси — dispatcher ЭМАС (эга 2026-12-07)
  } catch (_) {
    return false;
  }
}

/** Seat qaytarish — har doim seatCapacity bilan cheklanadi (bitta manba: intercity_expiry.js). */
const intercityRestoredSeats = intercityExpiry.restoredSeats;

/**
 * Haydovchining taksi capability holati — tranzaksiya ichida (o'qish).
 * `users/{12|9 xonali}.accountId` → `provider_capabilities` (courier_auth
 * bilan bir xil yo'l). Capability yo'q (eski / admin qo'shgan e'lon) → null.
 */
async function taxiStatusForPhoneInTx(tx, phone) {
  const uid12 = canonicalUid(phone);
  if (!/^\d{9,}$/.test(uid12)) return null;
  const forms = /^998\d{9}$/.test(uid12) ? [uid12, uid12.slice(3)] : [uid12];
  for (const id of forms) {
    const u = await tx.get(db.collection('users').doc(id));
    if (!u.exists) continue;
    const accountId = String((u.data() || {}).accountId || '');
    if (!accountId) return null;
    const cap = await tx.get(db.collection('provider_capabilities').doc(accountId));
    return capabilitiesModel.statusOf(cap.exists ? (cap.data() || {}) : {}, 'taxi');
  }
  return null;
}

exports.intercityCreateBooking = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Auth required');
  }
  const userKey = callerPhone(context);
  if (!userKey || userKey.length < 9) {
    throw new functions.https.HttpsError('failed-precondition', 'phone_required');
  }

  const driverId = String(data.driverId || '').trim();
  const passengers = parseInt(String(data.passengers ?? 0), 10);
  // Client yuborgan narx — faqat "men shu narxni ko'rgandim" deyish uchun.
  // HAQIQIY narx haydovchi hujjatidan (`price`) tranzaksiya ichida o'qiladi.
  const shownPricePerSeat = parseInt(String(data.pricePerSeat ?? 0), 10);
  if (!driverId) {
    throw new functions.https.HttpsError('invalid-argument', 'driverId');
  }
  if (!Number.isFinite(passengers) || passengers < 1 || passengers > 8) {
    throw new functions.https.HttpsError('invalid-argument', 'passengers');
  }

  const userName = String(data.userName || '').trim();
  const userGender = String(data.userGender || '').trim();
  const userBirthDate = String(data.userBirthDate || '').trim();
  const fromCity = String(data.fromCity || '').trim();
  const toCity = String(data.toCity || '').trim();
  const district = String(data.district || '').trim();
  const depMs = Number(data.departureTimeMs);
  const departureTime = Number.isFinite(depMs) && depMs > 0
    ? admin.firestore.Timestamp.fromMillis(depMs)
    : null;
  const idem = String(data.idempotencyKey || '').trim();

  const bookingsCol = db.collection('intercity_bookings');
  const driverRef = db.collection('intercity_drivers').doc(driverId);
  const clientRef = driverRef.collection('clients').doc(userKey);
  const lockRef = db.collection('intercity_booking_locks')
      .doc(`${driverId}_${userKey}`);
  const passengerLockRef = db.collection('intercity_passenger_locks')
      .doc(userKey);
  const idemRef = idem
    ? db.collection('intercity_booking_idem').doc(idem)
    : null;
  const bookingRef = bookingsCol.doc();
  // Аниқ ёш (эга 2026-12-19, розиликсиз): фақат СЕРВЕР манбаидан (`users/{caller}.birthDate`), клиент
  // юборган `userBirthDate` эмас; бронга фақат ҳисобланган ёш (йил) ёзилади. Транзакциядан ТАШҚАРИДА
  // (users ҳужжатига қулф/рақобат йўқ); ўқиб бўлмаса null — бронь шу сабабли йиқилмайди.
  const userAge = await intercityAge.readUserAge(db, userKey);

  return db.runTransaction(async (tx) => {
    // ── READS ────────────────────────────────────────────────────────
    if (idemRef) {
      const idemSnap = await tx.get(idemRef);
      if (idemSnap.exists) return (idemSnap.data() || {}).result;
    }
    const driverSnap = await tx.get(driverRef);
    if (!driverSnap.exists) {
      throw new functions.https.HttpsError('not-found', 'driver_not_found');
    }
    const driver = driverSnap.data() || {};
    const lockSnap = await tx.get(lockRef);
    const pLockSnap = await tx.get(passengerLockRef);
    const clientSnap = await tx.get(clientRef);
    const driverTaxiStatus = await taxiStatusForPhoneInTx(tx, driverId);

    const activeBlocks = async (snap) => {
      if (!snap.exists) return false;
      const id = String((snap.data() || {}).bookingId || '');
      if (!id) return false;
      const bSnap = await tx.get(bookingsCol.doc(id));
      if (!bSnap.exists) return false;
      const st = String((bSnap.data() || {}).status || '');
      return st === 'pending' || st === 'confirmed';
    };
    if (await activeBlocks(lockSnap)) {
      throw new functions.https.HttpsError(
          'already-exists', 'already_booked_driver');
    }
    if (await activeBlocks(pLockSnap)) {
      throw new functions.https.HttpsError('already-exists', 'already_active');
    }

    if (driver.isActive === false) {
      throw new functions.https.HttpsError(
          'failed-precondition', 'driver_inactive');
    }
    // Админ «Такси верификацияси»да тўхтатган (`suspended`) ҳайдовчининг
    // аввал чиққан эълони очиқ қолади — брон қабул қилинмайди (админ
    // аудити O-13). Мижозга `driver_inactive` (эски илова ҳам шу кодни
    // «рейс қабул қилмайди» деб кўрсатади); диагностика — логда.
    if (driverTaxiStatus === capabilitiesModel.COMMON.suspended) {
      console.warn(JSON.stringify({
        action: 'intercityCreateBooking', result: 'rejected',
        errorCode: 'DRIVER_SUSPENDED', driverId,
      }));
      throw new functions.https.HttpsError(
          'failed-precondition', 'driver_inactive');
    }
    const seats = Number(driver.seats) || 0;
    if (seats < passengers) {
      throw new functions.https.HttpsError(
          'failed-precondition', 'not_enough_seats');
    }

    // Narx — haqiqat manbai haydovchi hujjati, client emas.
    const pricePerSeat = Number(driver.price) || 0;
    if (!Number.isFinite(pricePerSeat) || pricePerSeat <= 0) {
      throw new functions.https.HttpsError(
          'failed-precondition', 'ride_not_accepting');
    }
    // Client boshqa narx ko'rsatgan bo'lsa — jim ravishda boshqa summaga
    // yozib qo'ymaymiz: UI yangilanib, foydalanuvchi qayta tasdiqlasin.
    if (shownPricePerSeat > 0 && shownPricePerSeat !== pricePerSeat) {
      throw new functions.https.HttpsError(
          'failed-precondition', 'price_changed');
    }
    const totalAmount = passengers * pricePerSeat;

    // Status SERVER tomonda hal qilinadi — client `confirmed` deb yubora olmaydi.
    const status = driver.autoAcceptBookings === true ? 'confirmed' : 'pending';
    const now = admin.firestore.FieldValue.serverTimestamp();
    const expiresAt = admin.firestore.Timestamp.fromMillis(
        Date.now() + 30 * 60000);
    const routeLabel = intercityRouteText(driver, {fromCity, toCity});

    // ── WRITES ───────────────────────────────────────────────────────
    tx.update(driverRef, {
      seats: seats - passengers,
      lastBookedAt: now,
      updatedAt: now,
    });
    tx.set(lockRef, {
      bookingId: bookingRef.id, driverId, userKey, updatedAt: now,
    });
    tx.set(passengerLockRef, {
      bookingId: bookingRef.id,
      driverId,
      userPhone: canonicalUid(userKey),
      createdAt: now,
    });
    tx.set(bookingRef, {
      userPhone: canonicalUid(userKey),
      userName,
      userGender,
      userBirthDate,
      driverId,
      driverPhone: String(driver.phone || ''),
      driverName: String(driver.name || ''),
      carNumber: String(driver.plate || driver.car || ''),
      fromCity,
      toCity,
      district,
      passengers,
      pricePerSeat,
      totalAmount,
      status,
      driverRouteLabel: routeLabel,
      createdAt: now,
      expiresAt,
      departureTime: departureTime || now,
      pickupAddress: '',
      dropoffNote: '',
      archivedByDriver: false,
      createdBy: 'cf',
      ...(status === 'confirmed' ? {confirmedAt: now} : {}),
      ...(userAge != null ? {userAge} : {}),
    });

    const clientPatch = {
      userName,
      userPhoneRaw: userKey,
      bookingCount: admin.firestore.FieldValue.increment(1),
      totalSpent: admin.firestore.FieldValue.increment(totalAmount),
      lastBookingAt: now,
      lastBookingId: bookingRef.id,
    };
    if (!clientSnap.exists) {
      clientPatch.firstBookingAt = now;
      clientPatch.completedCount = 0;
    }
    tx.set(clientRef, clientPatch, {merge: true});

    const driverPhone = digits(driver.phone || '');
    if (driverPhone.length >= 9) {
      tx.set(db.collection('notifications').doc(), {
        targetPhone: driverPhone,
        title: status === 'pending' ? '🔔 Янги брон сўрови!' : '🚗 Янги бронь!',
        body: `${userName || 'Йўловчи'} · ${routeLabel} · ${passengers} ўрин`,
        sent: false,
        type: status === 'pending'
          ? 'intercity_booking_pending'
          : 'intercity_booking',
        bookingId: bookingRef.id,
        priority: 'high',
        createdAt: now,
      });
    }
    if (status === 'confirmed') {
      tx.set(db.collection('notifications').doc(), {
        targetPhone: userKey,
        title: '✅ Брон тасдиқланди',
        body: `${routeLabel}. Ҳайдовчи сиз билан боғланади.`,
        sent: false,
        type: 'intercity_pickup_request',
        bookingId: bookingRef.id,
        createdAt: now,
      });
    }

    const result = {ok: true, bookingId: bookingRef.id, status};
    if (idemRef) tx.set(idemRef, {result, createdAt: now});
    return result;
  });
});

/**
 * Audit L2: bron bekor qilish sababi (`intercity_bookings.cancelCause`):
 *   passenger | driver_reject | trip_ended | new_trip | admin
 * Faqat HAYDOVCHI (yoki admin) `trip_ended`/`new_trip` ni ko'rsata oladi: yangi ilova
 * `cause` yuboradi, ESKI ilova esa `reason` matnini ("рейсни бекор", "янги рейс" /
 * "yangi reys") - orqaga moslik uchun shu matnlar faqat haydovchi/admin uchun hisobga
 * olinadi. Yo'lovchi yuborgan matn/`cause` hech qachon "reys tugadi" ma'nosini bermaydi
 * (aks holda haydovchiga xabar yuborilmay qolardi).
 */
const INTERCITY_DRIVER_CAUSES = ['trip_ended', 'new_trip'];
function intercityCancelCause({isPassenger, isDriver, reason, clientCause}) {
  if (isPassenger) return 'passenger';
  // Bu yerdan faqat haydovchi yoki admin o'tadi (ishtirokchi emas = permission-denied).
  const c = String(clientCause || '');
  if (INTERCITY_DRIVER_CAUSES.includes(c)) return c;
  const r = String(reason || '');
  if (r.includes('рейсни бекор')) return 'trip_ended';
  if (r.includes('янги рейс') || r.includes('yangi reys')) return 'new_trip';
  return isDriver ? 'driver_reject' : 'admin';
}

exports.intercityCancelBooking = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Auth required');
  }
  const caller = callerPhone(context);
  const bookingId = String(data.bookingId || '').trim();
  const reason = String(data.reason || '').trim();
  if (!bookingId) {
    throw new functions.https.HttpsError('invalid-argument', 'bookingId');
  }
  const isAdminCaller = await intercityCallerIsAdmin(caller);
  const bookingRef = db.collection('intercity_bookings').doc(bookingId);

  const outcome = await db.runTransaction(async (tx) => {
    const snap = await tx.get(bookingRef);
    if (!snap.exists) return {skipped: 'not_found'};
    const b = snap.data() || {};

    const isPassenger = intercityPhoneMatch(caller, b.userPhone);
    const isDriver = intercityPhoneMatch(caller, b.driverId) ||
        intercityPhoneMatch(caller, b.driverPhone);
    if (!isPassenger && !isDriver && !isAdminCaller) {
      throw new functions.https.HttpsError(
          'permission-denied', 'not_participant');
    }

    const status = String(b.status || '');
    if (status !== 'pending' && status !== 'confirmed') {
      return {skipped: 'not_active'};
    }

    const driverRef = db.collection('intercity_drivers').doc(String(b.driverId || ''));
    const driverSnap = await tx.get(driverRef);
    const userKey = digits(b.userPhone || '');
    const clientRef = userKey.length >= 9
      ? driverRef.collection('clients').doc(userKey)
      : null;
    const clientSnap = clientRef ? await tx.get(clientRef) : null;
    const lockRef = userKey.length >= 9
      ? db.collection('intercity_booking_locks')
          .doc(`${b.driverId}_${userKey}`)
      : null;
    const lockSnap = lockRef ? await tx.get(lockRef) : null;

    const now = admin.firestore.FieldValue.serverTimestamp();

    if (driverSnap.exists) {
      tx.update(driverRef, {
        seats: intercityRestoredSeats(driverSnap.data(), b.passengers),
        updatedAt: now,
      });
    }
    // Audit L2: bekor SABABI serverda aniqlanadi (`cancelCause`), yo'lovchiga
    // xabar mazmuni shunga bog'liq - klient yuborgan erkin matnga EMAS.
    const cancelCause = intercityCancelCause({
      isPassenger, isDriver, reason, clientCause: data.cause,
    });
    tx.update(bookingRef, {
      status: 'cancelled',
      cancelReason: reason,
      cancelCause,
      cancelledAt: now,
    });
    if (clientRef && clientSnap && clientSnap.exists) {
      tx.update(clientRef, {
        bookingCount: admin.firestore.FieldValue.increment(-1),
        totalSpent: admin.firestore.FieldValue.increment(
            -(Number(b.totalAmount) || 0)),
        lastBookingAt: now,
      });
    }
    if (lockRef && lockSnap && lockSnap.exists) {
      tx.update(lockRef, {
        bookingId: admin.firestore.FieldValue.delete(),
        updatedAt: now,
      });
    }

    return {
      ok: true, booking: b, cancelCause, byDriver: isDriver && !isPassenger,
    };
  });

  if (!outcome || outcome.ok !== true) {
    return {ok: false, skipped: (outcome && outcome.skipped) || 'unknown'};
  }

  const b = outcome.booking;
  const route = String(b.driverRouteLabel || '').trim() ||
      intercityRouteText(null, b);
  const passengerPhone = digits(b.userPhone || '');
  const driverPhone = digits(b.driverPhone || b.driverId || '');
  const tripEnded = outcome.cancelCause === 'trip_ended' ||
      outcome.cancelCause === 'new_trip';

  const writes = [];
  if (passengerPhone.length >= 9) {
    writes.push(db.collection('notifications').add({
      targetPhone: passengerPhone,
      title: tripEnded
        ? '❌ Рейс бекор — бронингиз ҳам ёпилди'
        : outcome.byDriver
          ? '❌ Ҳайдовчи бронни рад этди'
          : '❌ Брон бекор қилинди',
      body: `${route}. Ўринлар қайта бўшатилди.`,
      sent: false,
      type: 'intercity_booking_cancelled',
      bookingId,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    }));
  }
  // Yo'lovchi o'zi bekor qilgan bo'lsa — haydovchiga ham xabar (o'rin bo'shadi).
  if (!outcome.byDriver && !tripEnded && driverPhone.length >= 9) {
    writes.push(db.collection('notifications').add({
      targetPhone: driverPhone,
      title: '❌ Йўловчи бронни бекор қилди',
      body: `${String(b.userName || 'Йўловчи')} · ${route}. Ўрин(лар) бўшади.`,
      sent: false,
      type: 'intercity_booking_cancelled',
      bookingId,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    }));
  }
  await Promise.all(writes);
  return {ok: true};
});

exports.intercityCompleteBooking = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Auth required');
  }
  const caller = callerPhone(context);
  const bookingId = String(data.bookingId || '').trim();
  if (!bookingId) {
    throw new functions.https.HttpsError('invalid-argument', 'bookingId');
  }
  const isAdminCaller = await intercityCallerIsAdmin(caller);
  const bookingRef = db.collection('intercity_bookings').doc(bookingId);

  const outcome = await db.runTransaction(async (tx) => {
    const snap = await tx.get(bookingRef);
    if (!snap.exists) return {skipped: 'not_found'};
    const b = snap.data() || {};

    const isDriver = intercityPhoneMatch(caller, b.driverId) ||
        intercityPhoneMatch(caller, b.driverPhone);
    if (!isDriver && !isAdminCaller) {
      throw new functions.https.HttpsError('permission-denied', 'not_driver');
    }

    const status = String(b.status || '');
    if (status !== 'pending' && status !== 'confirmed') {
      return {skipped: 'not_active'};
    }

    const driverRef = db.collection('intercity_drivers').doc(String(b.driverId || ''));
    const driverSnap = await tx.get(driverRef);
    const now = admin.firestore.FieldValue.serverTimestamp();

    tx.update(bookingRef, {status: 'completed', completedAt: now});
    // Rейс davom etayotgan bo'lsa (isActive) — o'rin qayta bo'shatiladi.
    if (driverSnap.exists && (driverSnap.data() || {}).isActive !== false) {
      tx.update(driverRef, {
        seats: intercityRestoredSeats(driverSnap.data(), b.passengers),
        updatedAt: now,
      });
    } else if (driverSnap.exists) {
      tx.update(driverRef, {updatedAt: now});
    }
    return {ok: true, booking: b};
  });

  if (!outcome || outcome.ok !== true) {
    return {ok: false, skipped: (outcome && outcome.skipped) || 'unknown'};
  }
  const b = outcome.booking;
  const passengerPhone = digits(b.userPhone || '');
  if (passengerPhone.length >= 9) {
    const route = String(b.driverRouteLabel || '').trim() ||
        intercityRouteText(null, b);
    await db.collection('notifications').add({
      targetPhone: passengerPhone,
      title: '⭐ Сафар якунланди',
      body: `${String(b.driverName || 'Ҳайдовчи')} · ${route}. Раҳмат, яна кўрамиз!`,
      sent: false,
      type: 'intercity_trip_completed',
      bookingId,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  }
  return {ok: true};
});

exports.updateIntercityDriverRating = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError(
        'unauthenticated', 'Auth required');
  }
  // Audit H2 (2026-10): avval chaqiruvchi bron egasimi, bron `completed`mi,
  // haydovchi bron bilan mosmi — HECH NARSA tekshirilmasdi (istalgan
  // foydalanuvchi istalgan haydovchiga istalgan baho yoza olardi), bron
  // tranzaksiyadan TASHQARIDA o'qilgani uchun parallel chaqiruv bahoni
  // ikki marta sanardi. Endi hammasi BITTA tranzaksiyada; haydovchi
  // BRONDAN olinadi (klient `driverId`si faqat moslik tekshiruvi uchun).
  const caller = callerPhone(context);
  const rating = data && data.rating;
  const bookingId = String((data && data.bookingId) || '').trim();
  const clientDriverId = String((data && data.driverId) || '').trim();
  const reject = (code, msg, errorCode) => {
    console.warn(JSON.stringify({
      action: 'updateIntercityDriverRating', result: 'rejected', errorCode, bookingId,
    }));
    return new functions.https.HttpsError(code, msg);
  };
  if (typeof rating !== 'number' || !Number.isInteger(rating) ||
      rating < 1 || rating > 5) {
    throw reject('invalid-argument', 'Invalid rating', 'RATING_INVALID');
  }
  if (!bookingId) {
    throw reject('invalid-argument', 'bookingId', 'BOOKING_ID_MISSING');
  }

  const bookingRef = db.collection('intercity_bookings').doc(bookingId);
  const out = await db.runTransaction(async (t) => {
    const bookingSnap = await t.get(bookingRef);
    if (!bookingSnap.exists) {
      throw reject('not-found', 'Booking not found', 'BOOKING_NOT_FOUND');
    }
    const b = bookingSnap.data() || {};
    if (!intercityPhoneMatch(caller, b.userPhone)) {
      throw reject('permission-denied', 'not_passenger', 'RATING_NOT_PASSENGER');
    }
    if (b.passengerRating) return {ok: true, skipped: true};
    if (String(b.status || '') !== 'completed') {
      throw reject('failed-precondition', 'booking_not_completed',
          'RATING_BOOKING_NOT_COMPLETED');
    }
    const driverId = String(b.driverId || '').trim();
    if (!driverId) {
      throw reject('failed-precondition', 'booking_no_driver', 'RATING_NO_DRIVER');
    }
    if (clientDriverId && !intercityPhoneMatch(clientDriverId, driverId)) {
      throw reject('invalid-argument', 'driver_mismatch', 'RATING_DRIVER_MISMATCH');
    }

    const driverRef = db.collection('intercity_drivers').doc(driverId);
    const snap = await t.get(driverRef);
    if (!snap.exists) return {ok: true, skipped: true};
    const d = snap.data() || {};
    const totalRatings = (d.totalRatings ?? 0) + 1;
    const ratingSum = (d.ratingSum ?? 0) + rating;
    const avgRating =
        Math.round((ratingSum / totalRatings) * 10) / 10;

    t.update(driverRef, {
      totalRatings,
      ratingSum,
      avgRating,
      updatedAt: admin.firestore.FieldValue
          .serverTimestamp(),
    });
    t.update(bookingRef, {
      passengerRating: rating,
      ratedAt: admin.firestore.FieldValue
          .serverTimestamp(),
    });
    return {ok: true};
  });
  return out;
});

exports.onIntercityPickupUpdated = functions.runWith(fnCaps.trigger()).firestore
  .document('intercity_bookings/{bookingId}')
  .onUpdate(async (change, context) => {
    const before = change.before.data() || {};
    const after = change.after.data() || {};

    const hadGps = before.pickupLat != null &&
        before.pickupLng != null;
    const hasGps = after.pickupLat != null &&
        after.pickupLng != null;

    if (hadGps || !hasGps) return null;

    const driverPhone = after.driverId ?? '';
    const userName = after.userName ?? 'Йўловчи';
    const pickup = after.pickupAddress ?? '';

    if (!driverPhone) return null;

    try {
      await db.collection('notifications').add({
        targetPhone: driverPhone,
        title: '📍 Йўловчи манзил юборди',
        body: `${userName}: ${pickup || 'GPS координата'}`,
        type: 'intercity_passenger_gps',
        bookingId: context.params.bookingId,
        sent: false,
        priority: 'high',
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      console.log(
        `onIntercityPickupUpdated: notified ${driverPhone}`,
      );
    } catch (e) {
      console.error('onIntercityPickupUpdated error:', e);
    }
    return null;
  });

/** Тасдиқланган бронлар — жўнашдан ~30 дақ олдин эслатма (бир марта). */
async function sendIntercityDepartureReminders() {
  const nowMs = Date.now();
  const windowStart = admin.firestore.Timestamp.fromMillis(nowMs + 25 * 60000);
  const windowEnd = admin.firestore.Timestamp.fromMillis(nowMs + 40 * 60000);

  let snap;
  try {
    snap = await db.collection('intercity_bookings')
      .where('status', '==', 'confirmed')
      .where('departureTime', '>=', windowStart)
      .where('departureTime', '<=', windowEnd)
      .get();
  } catch (e) {
    console.error('intercityDepartureReminders query:', e.message || e);
    return;
  }

  let batch = db.batch();
  let writes = 0;

  for (const doc of snap.docs) {
    const b = doc.data();
    if (b.departureReminderSent === true) continue;
    const phone = digits(b.userPhone || '');
    if (phone.length < 9) continue;

    // Audit M5: soat Toshkent (UTC+5) bo'yicha - `getHours()` server vaqt zonasi
    // (Cloud Functions'da UTC) bo'yicha 5 soat kam ko'rsatardi. Avto-surish bilan bir xil yordamchi.
    const depMs = b.departureTime && b.departureTime.toMillis
      ? b.departureTime.toMillis()
      : nowMs;
    const depText = tashkentHhmm(depMs);
    const driverName = b.driverName || 'Ҳайдовчи';
    const route = [b.fromCity, b.toCity].filter(Boolean).join(' → ') || 'Шаҳарлараро';

    const notifRef = db.collection('notifications').doc();
    batch.set(notifRef, {
      targetPhone: phone,
      title: '🚗 Жўнаш вақти яқин',
      body: `${driverName} · ${route} · соат ${depText} да жўнаш. Тайёрланинг!`,
      sent: false,
      type: 'intercity_departure_reminder',
      bookingId: doc.id,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    batch.update(doc.ref, { departureReminderSent: true });
    writes += 2;
    if (writes >= 450) {
      await batch.commit();
      batch = db.batch();
      writes = 0;
    }
  }
  if (writes > 0) await batch.commit();
}

function adminNewsFcmPayload(d) {
  const title = String(d.title || '').trim();
  const body = String(d.body || '').trim();
  if (!title) return null;
  const category = String(d.category || 'info');
  const tab = category === 'order' ? 'orders' : 'general';
  const dataType = category === 'order' ? 'order' : 'general';
  return {
    title: title.startsWith('📢') ? title : `📢 ${title}`,
    body: body.slice(0, 120) || title,
    data: { type: dataType, screen: 'news', tab },
  };
}

/**
 * Аудитория бўйича FCM tokenlar (битта token — битта user) ва улар ўқилган `users` ҳужжатлари
 * (`{ token, refs }`, эга 2026-12-14). «Ҳайдовчи» ҳуқуқдан аниқланади — `driver_audience.js`.
 */
function collectFcmTargetsForAudience(audience) {
  return driverAudience.collectFcmTargetsForAudience(db, audience);
}

async function sendFcmBroadcast(targets, payload) {
  if (!targets.length || !payload) return 0;
  const chunkSize = 500;
  let sent = 0;
  for (let i = 0; i < targets.length; i += chunkSize) {
    const chunk = targets.slice(i, i + chunkSize);
    const messages = chunk.map(({ token }) => ({
      token,
      notification: { title: payload.title, body: payload.body },
      data: payload.data,
      android: { priority: 'high' },
    }));
    try {
      const resp = await admin.messaging().sendEach(messages);
      sent += resp.successCount || 0;
      await fcmCleanup.afterSendEach(resp, chunk, { source: 'adminNewsBroadcast' });
    } catch (e) {
      console.error('sendFcmBroadcast batch error:', e.message || e);
    }
  }
  return sent;
}

const ADMIN_NEWS_SKIP_PUSH_SOURCES = new Set([
  'order_status',
  'order_placed',
  'ad_moderation',
  'sell_offer',
  'identity_request',
  'system',
]);

/** Админ promo хабарлари учун FCM (create ёки pushResendAt). */
async function deliverAdminNewsPush(docRef, d) {
  const source = String(d.source || '').trim();
  if (source && ADMIN_NEWS_SKIP_PUSH_SOURCES.has(source)) {
    return { skipped: true, reason: 'skip_source', sent: 0 };
  }

  const payload = adminNewsFcmPayload(d);
  if (!payload) return { skipped: true, reason: 'no_title', sent: 0 };

  const uid = digits(d.targetUserId || '');
  if (uid.length >= 9) {
    const userDoc = await db.collection('users').doc(uid).get();
    const token = userDoc.data()?.fcmToken;
    if (!token) {
      return { skipped: true, reason: 'no_token', sent: 0 };
    }
    try {
      await admin.messaging().send({
        token,
        notification: { title: payload.title, body: payload.body },
        data: payload.data,
        android: { priority: 'high' },
      }).catch(async (e) => {
        await fcmCleanup.afterSendError(e, { token, refs: [userDoc.ref], source: 'deliverAdminNewsPush' });
        throw e; // аввалгидек пастдаги catch
      });
      await docRef.set(
        {
          pushBroadcastAt: admin.firestore.FieldValue.serverTimestamp(),
          pushSentCount: 1,
        },
        { merge: true },
      );
      return { skipped: false, sent: 1 };
    } catch (e) {
      console.error('deliverAdminNewsPush personal FCM:', e.message || e);
      return { skipped: false, sent: 0, error: e.message || String(e) };
    }
  }

  const audience = String(d.audience || 'all');
  const targets = await collectFcmTargetsForAudience(audience);
  if (targets.length === 0) {
    console.log(`deliverAdminNewsPush broadcast: audience=${audience}, tokens=0`);
    return { skipped: false, sent: 0, tokens: 0 };
  }
  const sent = await sendFcmBroadcast(targets, payload);
  console.log(`deliverAdminNewsPush broadcast: audience=${audience}, tokens=${targets.length}, sent=${sent}`);
  try {
    await docRef.set(
      {
        pushBroadcastAt: admin.firestore.FieldValue.serverTimestamp(),
        pushSentCount: sent,
      },
      { merge: true },
    );
  } catch (e) {
    console.error('deliverAdminNewsPush pushBroadcastAt patch:', e.message || e);
  }
  return { skipped: false, sent, tokens: targets.length };
}

// Админ қўлда ёзган хабар — FCM (notifyUserInApp / буюртма триггерлари алohida).
exports.onAdminNewsCreate = functions
  .runWith(fnCaps.trigger({ timeoutSeconds: 300, memory: '512MB' }))
  .firestore
  .document('admin_news/{newsId}')
  .onCreate(async (snap) => {
    const d = snap.data() || {};
    // Умумий хабарда `targetUserId: ''` бўлсин: илова уларни
    // `where('targetUserId', '==', '')` билан сўрайди, майдони йўқ ҳужжат
    // эса бундай сўровга тушмайди (админ аудити O-4 — шахсий чекларни
    // ёпиш режаси). Эски админ панел ва бошқа ёзувчилар учун ҳимоя тўри;
    // `onAdminNewsUpdate` фақат `pushResendAt`га қарайди — цикл йўқ.
    if (d.targetUserId === undefined || d.targetUserId === null) {
      await snap.ref.set({ targetUserId: '' }, { merge: true }).catch((err) => {
        console.error('admin_news targetUserId normalize:', err.message || err);
      });
    }
    await Promise.all([
      // `notifyUserInApp` push'ни ўзи юборган — иккинчиси керак эмас.
      // Админнинг «Push qayta yuborish»и (`onAdminNewsUpdate`) ишлайверади.
      d.pushDirect === true
        ? Promise.resolve({ skipped: true, reason: 'push_direct', sent: 0 })
        : deliverAdminNewsPush(snap.ref, d),
      bumpHomeNewsBadge(d).catch((err) => {
        console.error('bumpHomeNewsBadge:', err.message || err);
      }),
    ]);
    return null;
  });

/** Админ «Push qayta yuborish» — pushResendAt ўзгарса қайта FCM. */
exports.onAdminNewsUpdate = functions
  .runWith(fnCaps.trigger({ timeoutSeconds: 300, memory: '512MB' }))
  .firestore
  .document('admin_news/{newsId}')
  .onUpdate(async (change) => {
    const before = change.before.data() || {};
    const after = change.after.data() || {};
    const beforeMs = before.pushResendAt && before.pushResendAt.toMillis
      ? before.pushResendAt.toMillis()
      : 0;
    const afterMs = after.pushResendAt && after.pushResendAt.toMillis
      ? after.pushResendAt.toMillis()
      : 0;
    if (!afterMs || afterMs === beforeMs) return null;
    await deliverAdminNewsPush(change.after.ref, after);
    return null;
  });

exports.onNotificationCreate = functions.runWith(fnCaps.trigger()).firestore
  .document('notifications/{notificationId}')
  .onCreate(async (snap) => {
    const data = snap.data() || {};
    if (data.sent === true) return;

    const title = String(data.title || 'Хабар');
    const body = String(data.body || '');
    const type = String(data.type || 'general');
    const bookingId = String(data.bookingId || '');
    const target = data.targetPhone || '';

    const token = await resolveFcmToken(target);
    const driverAlarmTypes = new Set([
      'intercity_booking_pending',
      'intercity_booking',
    ]);
    const passengerIntercityTypes = new Set([
      'intercity_pickup_request',
      'intercity_seats_update',
      'intercity_departure_reminder',
      'intercity_trip_completed',
      'intercity_booking_cancelled',
    ]);

    if (token) {
      let screen = String(data.screen || '');
      if (!screen) {
        if (passengerIntercityTypes.has(type)) {
          screen = 'intercity';
        } else if (type === 'trip_accepted') {
          screen = 'marshrut';
        }
      }
      const fcmData = { type, bookingId, screen };
      if (type === 'order' || type.startsWith('order_')) {
        fcmData.tab = 'orders';
      }
      // yuk_listing_* — klient e'lonni ro'yxat tepasiga chiqaradi.
      if (data.listingId) fcmData.listingId = String(data.listingId);
      const message = {
        token,
        notification: { title, body },
        data: fcmData,
        android: { priority: 'high' },
      };
      if (driverAlarmTypes.has(type)) {
        message.android = {
          priority: 'high',
          notification: {
            channelId: 'intercity_driver_alarm',
            sound: 'incoming_ring',
            priority: 'max',
            defaultSound: true,
          },
        };
      } else if (passengerIntercityTypes.has(type)) {
        message.android = {
          priority: 'high',
          notification: {
            channelId: 'taxi_channel',
            priority: 'high',
          },
        };
      }
      try {
        await admin.messaging().send(message);
      } catch (e) {
        console.error('onNotificationCreate FCM xato:', e.message || e);
        await fcmCleanup.afterSendError(e, { token, refs: fcmTokenRefsForPhone(target), source: 'onNotificationCreate' });
      }
    }

    try {
      await snap.ref.update({ sent: true });
    } catch (e) {
      console.error('onNotificationCreate sent patch:', e.message || e);
    }
  });

function normalizeTimeoutAutoPauseStreak(raw) {
  const value = Number(raw);
  if (!Number.isFinite(value) || value < 1) return 5;
  if (value > 20) return 20;
  return Math.floor(value);
}

/** `marshrut_dispatch_events` hujjati — ilovadagi `_logDispatchEventFromTrip` shakli. */
function marshrutDispatchEventDoc(tripId, type, d, extra = {}) {
  return {
    tripId,
    type,
    dispatchMode: d.dispatchMode || 'queue',
    dispatchSessionId: d.dispatchSessionId || '',
    dispatchAttempt: d.dispatchAttempt || 1,
    dispatchTotal: d.dispatchTotal || 1,
    userPhone: d.userPhone || '',
    pickupMfy: d.pickupMfy || '',
    dropoffMfy: d.dropoffMfy || '',
    driverId: d.targetDriverId || '',
    driverName: d.driverName || '',
    driverPhone: d.driverPhone || '',
    scheduleId: d.scheduleId || '',
    offerTimeoutSeconds: d.offerTimeoutSeconds || 0,
    ...extra,
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
  };
}

/**
 * Marshrut `pending` taklifini yopish — BITTA tranzaksiyada (2026-10-08).
 *
 *   expired   — timeout siyosati: queue streak +1 (chegarada avto-pauza +
 *               `driver_auto_paused` event), queue/schedules/drivers
 *               `todayTimeouts` +1, `timeout` event.
 *   cancelled — yo'lovchi kutishda bekor qildi: queue streak 0, `cancelled` event.
 * Ikkalasida ham `users/{phone}/marshrut_state/active` (shu trip bo'lsa).
 *
 * Faqat trip hali `pending` bo'lsa yopadi — qayta chaqiruv, sweep va eski
 * ilova bilan poygada IKKI MARTA hisoblamaydi. Avval sweep so'rovdagi eski
 * snapshot bo'yicha siyosatni qo'llardi (trip orada yopilgan bo'lsa ham),
 * siyosatning o'zi esa 4 ta alohida yozuv edi.
 *
 * Avval bularni yo'lovchi ILOVASI begona haydovchi hujjatlariga yozardi —
 * shuning uchun rules begona yozuvni yopa olmasdi (driver_work_patch_rules).
 * Qaytaradi: { closed, status } — status: tranzaksiya ko'rgan holat.
 */
async function closeMarshrutPendingOffer(tripRef, outcome) {
  const { FieldValue } = admin.firestore;
  let result = { closed: false, status: '' };
  await db.runTransaction(async (t) => {
    const snap = await t.get(tripRef);
    const d = snap.exists ? (snap.data() || {}) : {};
    result = { closed: false, status: String(d.status || '') };
    if (d.taxiType !== 'marshrut' || d.status !== 'pending') return;

    const tripId = tripRef.id;
    const driverId = String(d.targetDriverId || '');
    const scheduleId = String(d.scheduleId || '');
    const phone = digits(d.userPhone);
    const queueRef = driverId ? db.collection('queue').doc(driverId) : null;
    const activeRef = phone.length >= 9
      ? db.collection('users').doc(phone).collection('marshrut_state').doc('active')
      : null;
    // O'qishlar — yozuvlardan OLDIN.
    const [queueSnap, settingsSnap, activeSnap] = await Promise.all([
      queueRef ? t.get(queueRef) : Promise.resolve(null),
      outcome === 'expired'
        ? t.get(db.collection('settings').doc('app')) : Promise.resolve(null),
      activeRef ? t.get(activeRef) : Promise.resolve(null),
    ]);
    const now = FieldValue.serverTimestamp();
    const events = db.collection('marshrut_dispatch_events');

    if (outcome === 'expired') {
      t.update(tripRef, { status: 'expired', expiredAt: now });
      if (driverId) {
        if (queueSnap && queueSnap.exists) {
          const pauseAt = normalizeTimeoutAutoPauseStreak(
              settingsSnap && settingsSnap.exists
                ? (settingsSnap.data() || {}).marshrutTimeoutAutoPauseStreak
                : undefined);
          const streakAfter =
            Number((queueSnap.data() || {}).dispatchTimeoutStreak || 0) + 1;
          const patch = {
            dispatchTimeoutStreak: streakAfter,
            dispatchTimeoutCount: FieldValue.increment(1),
            todayTimeouts: FieldValue.increment(1),
            lastTimeoutAt: now,
            updatedAt: now,
          };
          if (streakAfter >= pauseAt) {
            patch.isActive = false;
            patch.autoPausedReason = 'dispatch_timeout_streak';
            patch.autoPausedAt = now;
            t.set(events.doc(), marshrutDispatchEventDoc(tripId, 'driver_auto_paused', d, {
              reason: `${pauseAt} consecutive timeouts`,
              timeoutStreak: streakAfter,
              timeoutAutoPauseStreak: pauseAt,
            }));
          }
          t.set(queueRef, patch, { merge: true });
        }
        if (scheduleId) {
          t.set(db.collection('schedules').doc(scheduleId),
              { todayTimeouts: FieldValue.increment(1), updatedAt: now }, { merge: true });
        }
        t.set(db.collection('drivers').doc(driverId),
            { todayTimeouts: FieldValue.increment(1), updatedAt: now }, { merge: true });
      }
      t.set(events.doc(), marshrutDispatchEventDoc(tripId, 'timeout', d));
    } else {
      t.update(tripRef, { status: 'cancelled', cancelledBy: 'user', cancelledAt: now });
      if (queueSnap && queueSnap.exists) {
        t.set(queueRef, { dispatchTimeoutStreak: 0, updatedAt: now }, { merge: true });
      }
      t.set(events.doc(), marshrutDispatchEventDoc(tripId, 'cancelled', d));
    }
    if (activeSnap && activeSnap.exists
        && String((activeSnap.data() || {}).tripId || '') === tripId) {
      t.set(activeRef, { status: outcome, updatedAt: now }, { merge: true });
    }
    result = { closed: true, status: outcome };
  });
  return result;
}

// ─── Trip + Booking TTL cleanup ───────────────────────────────────────────────
// Har 1 daqiqada: muddati o'tgan pending/searching trips va intercity bronlarni yopish
exports.expirePendingTrips = fnCaps.schedule(functions.runWith(fnCaps.scheduler()).pubsub, 'every 1 minutes')
  .onRun(async () => {
    const now = admin.firestore.Timestamp.now();

    await sendIntercityDepartureReminders();

    // 1. trips kolleksiyasi (local taxi + marshrut)
    const [pendingSnap, searchingSnap] = await Promise.all([
      db.collection('trips').where('status', '==', 'pending')
        .where('expiresAt', '<', now).get(),
      db.collection('trips').where('status', '==', 'searching')
        .where('expiresAt', '<', now).get(),
    ]);

    // 2. intercity_bookings — faqat pending (confirmed muddati o'tmasin) (#10)
    const intercitySnap = await db.collection('intercity_bookings')
      .where('status', '==', 'pending')
      .where('expiresAt', '<', now)
      .get();

    // 3. ads — ИШ ТОП: active|pending → completed; cheap_product → inactive
    const [expiredAdsActiveSnap, expiredAdsPendingSnap] = await Promise.all([
      db.collection('ads')
        .where('status', '==', 'active')
        .where('expiresAt', '<', now)
        .get(),
      db.collection('ads')
        .where('status', '==', 'pending')
        .where('expiresAt', '<', now)
        .get(),
    ]);
    const expiredAdsSnap = {
      docs: [...expiredAdsActiveSnap.docs, ...expiredAdsPendingSnap.docs],
      get size() { return this.docs.length; },
    };

    // 3b/3c. yuk_listings — 48 soat expiry + T−6h ogohlantirish (yuk_intercity.js,
    // o'z batch'i). Boshqa modullardan mustaqil — xato bo'lsa trips/ads/bron
    // qismi davom etsin.
    let yukStats = { closed: 0, warn: 0 };
    try {
      yukStats = await yukIntercity.runExpiry(now);
    } catch (e) {
      console.error('expirePendingTrips yukIntercity.runExpiry', e.message || e);
    }

    const allDocs = [
      ...pendingSnap.docs,
      ...searchingSnap.docs,
    ];

    let batch = db.batch();
    let writes = 0;

    // trips → expired (faqat hali searching/pending bo'lsa — accept race himoyasi)
    async function expireTripIfStillOpen(ref) {
      await db.runTransaction(async (t) => {
        const snap = await t.get(ref);
        if (!snap.exists) return;
        const cur = snap.data() || {};
        const st = String(cur.status || '');
        if (st !== 'pending' && st !== 'searching') return;
        // Mahalliy taksi: haydovchi tark etgan (accepted → searching) trip'ga
        // yangi qidiruv oynasi — releasedAt + 3 daqiqa (eski expiresAt emas).
        const releasedMs = cur.releasedAt && cur.releasedAt.toMillis
          ? cur.releasedAt.toMillis() : 0;
        if (st === 'searching' && releasedMs > 0) {
          const renewedMs = releasedMs + 3 * 60 * 1000;
          const expMs = cur.expiresAt && cur.expiresAt.toMillis
            ? cur.expiresAt.toMillis() : 0;
          if (renewedMs > now.toMillis()) {
            if (renewedMs > expMs) {
              t.update(ref, {
                expiresAt: admin.firestore.Timestamp.fromMillis(renewedMs),
              });
            }
            return;
          }
        }
        t.update(ref, {
          status: 'expired',
          expiredAt: admin.firestore.FieldValue.serverTimestamp(),
        });
      });
    }
    // Marshrut: yopish + timeout siyosati bitta tranzaksiyada, faqat trip
    // HALI pending bo'lsa (yo'lovchi `marshrutPassengerCloseOffer` bilan
    // orada yopgan bo'lsa — qayta hisoblanmaydi).
    await Promise.all(allDocs.map((doc) => {
      const d = doc.data();
      if (d.taxiType === 'marshrut' && d.status === 'pending') {
        return closeMarshrutPendingOffer(doc.ref, 'expired').catch((e) => {
          console.error('closeMarshrutPendingOffer', doc.id, e.message || e);
        });
      }
      return expireTripIfStillOpen(doc.ref);
    }));

    for (const doc of expiredAdsSnap.docs) {
      const adType = String((doc.data() || {}).type || '');
      if (adType === 'cheap_product') {
        batch.update(doc.ref, {
          status: 'inactive',
          autoExpiredAt: admin.firestore.FieldValue.serverTimestamp(),
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
          // Аралаш эълони 3 ой қайта очилмаса расмлари ўчади (эга 2026-12-07; expired_photo_purge.js).
          [expiredPhotoPurge.DUE]: admin.firestore.Timestamp.fromMillis(expiredPhotoPurge.dueAtMs(now.toMillis())),
        });
      } else {
        batch.update(doc.ref, {
          status: 'completed',
          autoExpiredAt: admin.firestore.FieldValue.serverTimestamp(),
          editedAt: admin.firestore.FieldValue.serverTimestamp(),
        });
      }
      writes++;
      if (writes >= 450) {
        await batch.commit();
        batch = db.batch();
        writes = 0;
      }
    }

    // intercity_bookings → expired + seat qaytarish. Audit M4 (2026-10): har bron O'Z
    // tranzaksiyasida (`intercity_expiry.js`) - holat qayta tekshiriladi (accept/cancel
    // bilan poyga), o'rin seatCapacity'dan oshmaydi, ikki marta qaytmaydi.
    const expiredIntercityDriverIds = new Set();
    let intercityExpired = 0;
    for (const doc of intercitySnap.docs) {
      try {
        const res = await intercityExpiry.expireIntercityBooking({
          db, admin, bookingRef: doc.ref, nowMs: now.toMillis(),
        });
        if (res.ok) {
          intercityExpired += 1;
          if (res.driverId) expiredIntercityDriverIds.add(res.driverId);
        }
      } catch (e) {
        // Keyingi daqiqada qayta uriniladi (bron hali `pending`; tranzaksiya idempotent).
        console.error(JSON.stringify({
          action: 'expireIntercityBooking', result: 'error', errorCode: 'INTERCITY_EXPIRE_FAILED',
          bookingId: doc.id, message: e && e.message,
        }));
      }
    }

    if (writes > 0) await batch.commit();

    for (const driverId of expiredIntercityDriverIds) {
      await updateDriverGenderStats(driverId);
    }

    console.log(
      `expirePendingTrips: trips=${allDocs.length}, intercity=${intercitySnap.size}, intercityExpired=${intercityExpired}`
        + `, yukClosed=${yukStats.closed}, yukWarn=${yukStats.warn}`,
    );
    return null;
  });

// refreshYukDemoPresence (tuman ichi demo backfill) → functions/yuk_local.js

// ═══════════════════════════════════════════════════════════════════
// AVAGram klip ulashish sahifasi — `/clip/{id}` (hosting rewrite).
// Telegram/Facebook/Instagram preview kartochkasi uchun OG meta teglari
// SERVER tomonda tayyor bo'lishi shart (crawler JS ishlatmaydi), shuning
// uchun Flutter web SPA emas, shu funksiya HTML qaytaradi.
// ═══════════════════════════════════════════════════════════════════
const tvClipPage = require('./tv_clip_page');

const AVA_PUBLIC_BASE = 'https://master-taxi-gurlan.web.app';
const AVA_APP_DOWNLOAD_PAGE = `${AVA_PUBLIC_BASE}/downloads/`;
// Google Play — «AVA Zona» (uz.ava.gurlan). Ilova o'rnatilgan bo'lsa Play
// «Ochish», bo'lmasa «O'rnatish» ko'rsatadi — asosiy yo'l shu.
const AVA_PLAY_URL =
    'https://play.google.com/store/apps/details?id=uz.ava.gurlan';

exports.clipPage = functions
  .runWith(fnCaps.http({memory: '256MB', timeoutSeconds: 30}))
  .https.onRequest(async (req, res) => {
    // `/clip/abc123` yoki `/clip/abc123/` → 'abc123'
    const raw = String(req.path || '').replace(/^\/+|\/+$/g, '');
    const clipId = raw.split('/').filter(Boolean).pop() || '';

    const notFound = () => {
      // Havola o'lik bo'lmasin — 200 bilan "topilmadi" sahifasi qaytadi,
      // aks holda Telegram preview o'rniga xato ko'rsatadi.
      res.set('Cache-Control', 'public, max-age=60');
      res.status(200).send(
          tvClipPage.buildClipNotFoundHtml({
            appUrl: AVA_PLAY_URL,
            altUrl: AVA_APP_DOWNLOAD_PAGE,
          }));
    };

    if (!tvClipPage.isSafeClipId(clipId) || clipId === 'clip') {
      notFound();
      return;
    }

    try {
      const snap = await db.collection('tv_clips').doc(clipId).get();
      const clip = snap.exists ? snap.data() : null;
      // Faqat ommaga ochiq, tayyor klip — pending/blocked sizib chiqmasin.
      const isPublic = clip &&
          String(clip.status || 'active') === 'active' &&
          String(clip.processingStatus || 'ready') === 'ready';
      if (!isPublic) {
        notFound();
        return;
      }
      res.set('Cache-Control', 'public, max-age=300');
      res.status(200).send(tvClipPage.buildClipPageHtml({
        clip,
        pageUrl: `${AVA_PUBLIC_BASE}/clip/${clipId}`,
        appUrl: AVA_PLAY_URL,
        altUrl: AVA_APP_DOWNLOAD_PAGE,
      }));
    } catch (e) {
      console.error('clipPage error:', clipId, e);
      notFound();
    }
  });

// Дўконнинг доимий ҳаволаси ва QR — `/s/{publicId}` (hosting rewrite), getMyShopLink, resolveShopLink
// (2026-10-25, 5-босқич; functions/shop_links.js).
require('./shop_links').attachShopLinks(exports, {
  functions, db, admin, callerPhone, canonicalUid,
  publicBase: AVA_PUBLIC_BASE, playUrl: AVA_PLAY_URL, apkUrl: AVA_APP_DOWNLOAD_PAGE,
  ownerUidSvc, // resolveShopLink → `ownerUid` (махфийлик 2-қисм, эга 2026-12-15)
});
// Сотувчининг ўз Telegram канали: sellerTgChannelStatus/Prepare/Connect/Disconnect (2026-10-25; functions/seller_tg_channel.js).
require('./seller_tg_channel').attachSellerTgChannel(exports, { functions, db, admin, callerPhone, canonicalUid });
// Сотувчи статистикаси: recordShopEvent, shopStatsSeenCleanup (2026-10-25, 6-босқич; functions/shop_stats.js).
require('./shop_stats').attachShopStats(exports, { functions, db, admin, callerPhone, canonicalUid });

// ═══════════════════════════════════════════════════════════════════════════
// EV XARITASI — Maps Static API proksisi
// ═══════════════════════════════════════════════════════════════════════════
//
// Nega proksi: bosh sahifadagi EV bo'limi statik xarita RASMINI ko'rsatadi,
// u esa Maps Static API — veb-xizmat. Android'ga cheklangan kalit veb-xizmat
// so'rovida ISHLAMAYDI (Google hujjati: "kalitga Android cheklovini qo'ysangiz
// uni boshqa platformalarda ishlata olmaysiz"). Cheklovsiz kalitni esa APK
// ichiga solib bo'lmaydi — uni ochib o'qish mumkin va hisob bizniki.
//
// Shuning uchun kalit FAQAT shu yerda: `MAPS_STATIC_KEY` (Secret Manager,
// quyida `runWith({secrets})` orqali bog'lanadi). Ilova rasmni shu
// funksiyadan so'raydi.
//
// Suiiste'moldan himoya:
//   1. Firebase ID token shart (ilova foydalanuvchisi bo'lishi kerak);
//   2. barcha parametrlar qat'iy chegarada — o'lcham, zoom, marker soni;
//   3. koordinata 3 kasrgacha yaxlitlanadi va O'zbekiston chegarasiga
//      qisiladi — shunda kesh yaxshi ishlaydi va so'rov soni oz bo'ladi;
//   4. javob 1 kunga keshlanadi (qurilmada CachedNetworkImage ham keshlaydi).

const evStaticMapQuery = require('./ev_static_map');

exports.evStaticMap = functions
  .runWith(fnCaps.http({
    memory: '256MB',
    timeoutSeconds: 20,
    // Secret Manager'дан. Илгари `functions/.env` орқали ОЧИҚ МАТНДА
    // environment variable сифатида деплой қилинарди — яъни лойиҳага
    // ўқиш ҳуқуқи бор ҳар ким ва ҳар қандай `gcloud functions describe`
    // чиқиши калитни кўрарди.
    secrets: ['MAPS_STATIC_KEY'],
  }))
  .https.onRequest(async (req, res) => {
    // Rasm `<img>` kabi olinadi — CORS ochiq bo'lsin (web admin uchun ham).
    res.set('Access-Control-Allow-Origin', '*');
    res.set('Access-Control-Allow-Headers', 'Authorization');
    if (req.method === 'OPTIONS') {
      res.status(204).send('');
      return;
    }

    const key = process.env.MAPS_STATIC_KEY;
    if (!key) {
      console.error('evStaticMap: MAPS_STATIC_KEY yo`q');
      res.status(503).send('map unavailable');
      return;
    }

    // Faqat ilova foydalanuvchisi — token ilovadan `Authorization` sarlavhasida
    // keladi (telefon yoki anonim sessiya, ikkalasi ham bo'ladi).
    const authHeader = String(req.get('Authorization') || '');
    const idToken = authHeader.startsWith('Bearer ')
      ? authHeader.slice(7).trim()
      : '';
    if (!idToken) {
      res.status(401).send('auth required');
      return;
    }
    try {
      await admin.auth().verifyIdToken(idToken);
    } catch (e) {
      res.status(401).send('auth required');
      return;
    }

    const url = 'https://maps.googleapis.com/maps/api/staticmap?' +
      `${evStaticMapQuery.buildStaticMapQuery(req.query || {})}&key=${key}`;

    try {
      const resp = await axios.get(url, {
        responseType: 'arraybuffer',
        timeout: 15000,
        validateStatus: () => true,
      });
      if (resp.status !== 200) {
        console.error('evStaticMap: Google', resp.status,
          Buffer.from(resp.data || '').toString('utf8').slice(0, 200));
        res.status(502).send('map unavailable');
        return;
      }
      res.set('Content-Type', resp.headers['content-type'] || 'image/png');
      // Xarita kuniga bir marta yangilansa yetarli — so'rov soni va hisob oz.
      res.set('Cache-Control', 'public, max-age=86400');
      res.status(200).send(Buffer.from(resp.data));
    } catch (e) {
      console.error('evStaticMap error:', e.message || e);
      res.status(502).send('map unavailable');
    }
  });

// Туман бўйича жонсиз харита расмлари — кунига бир марта, ўша `MAPS_STATIC_KEY` билан (эга 2026-12-06):
// districtStaticMapsDaily (05:00 Тошкент). Босқич `server_config/district_static_maps` (сукут OFF);
// ҳозир фақат `realty` (EV'да туман майдони йўқ — UNKNOWN). functions/district_static_maps.js.
require('./district_static_maps').attachDistrictStaticMaps(exports, { functions, db, admin, axios });

/**
 * Directions API proxy — brauzerdan to'g'ri chaqirib bo'lmaydi (CORS).
 * Flutter web bu funksiyani ishlatadi.
 */
exports.getDirections = functions
  .runWith({ secrets: ['DIRECTIONS_API_KEY'] })
  .https.onCall(async (data, context) => {
    const origin = String(data.origin || '');
    const destination = String(data.destination || '');
    const waypoints = String(data.waypoints || '');
    const mode = String(data.mode || 'driving');
    const language = String(data.language || 'uz');

    if (!origin || !destination) {
      throw new functions.https.HttpsError(
        'invalid-argument', 'origin va destination majburiy');
    }

    const apiKey = process.env.DIRECTIONS_API_KEY;
    if (!apiKey) {
      throw new functions.https.HttpsError(
        'internal', 'DIRECTIONS_API_KEY sozlanmagan');
    }

    const params = new URLSearchParams({
      origin,
      destination,
      mode,
      language,
      key: apiKey,
    });
    if (waypoints) params.append('waypoints', waypoints);

    try {
      const url = `https://maps.googleapis.com/maps/api/directions/json?${params}`;
      const response = await axios.get(url);
      return response.data;
    } catch (e) {
      throw new functions.https.HttpsError('internal', `Directions xatosi: ${e.message}`);
    }
  });

// Auto-offline: marshrut haydovchi lastSeenAt > 3 daqiqa bo'lsa
exports.marshrutDriverAutoOffline = fnCaps.schedule(functions.runWith(fnCaps.scheduler()).pubsub, 'every 2 minutes')
  .onRun(async () => {
    try {
      const cutoff = admin.firestore.Timestamp.fromMillis(
        Date.now() - 3 * 60 * 1000,
      );

      let staleSnap;
      try {
        staleSnap = await db.collection('drivers')
          .where('isOnline', '==', true)
          .where('lastSeenAt', '<', cutoff)
          .get();
      } catch (err) {
        if (err.code === 9 || (err.message && err.message.includes('index'))) {
          console.log('marshrutDriverAutoOffline: index not ready, skipping.');
          return null;
        }
        console.error('marshrutDriverAutoOffline query error:', err.message);
        return null;
      }

      if (!staleSnap || staleSnap.empty) return null;

      let batch = db.batch();
      let writes = 0;
      for (const doc of staleSnap.docs) {
        const data = doc.data();
        if (data.taxiType !== 'marshrut' && data.taxiType !== 'both') continue;

        const activeTripSnap = await db.collection('trips')
          .where('acceptedDriverId', '==', doc.id)
          .where('taxiType', '==', 'marshrut')
          .where('status', '==', 'accepted')
          .limit(1)
          .get();

        if (!activeTripSnap.empty) {
          console.log(`marshrutAutoOffline: skip ${doc.id} — has active trip`);
          continue;
        }

        batch.update(doc.ref, {
          isOnline: false,
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        });
        writes++;

        batch.set(
          db.collection('queue').doc(doc.id),
          {
            isActive: false,
            updatedAt: admin.firestore.FieldValue.serverTimestamp(),
          },
          { merge: true },
        );
        writes++;

        if (writes >= 450) {
          await batch.commit();
          batch = db.batch();
          writes = 0;
        }
      }
      if (writes > 0) {
        await batch.commit();
      }
      return null;
    } catch (err) {
      console.error('marshrutDriverAutoOffline error:', err.message || err);
      return null;
    }
  });

// ── [w3-marshrut BEGIN] Marshrut навбатдаги ўрин СЕРВЕРДА (эга 2026-12-15): `queue/{id}` ёзилса
// фақат тартибга таъсир қилганда `queue_positions/marshrut` қайта ҳисобланади. Батафсил — модулда.
require('./marshrut_queue_position').attachMarshrutQueuePosition(exports, { functions, db, admin, fnCaps });
// ── [w3-marshrut END] ──

/**
 * Marshrut yo'lovchi — o'z `pending` taklifini yopish (2026-10-08):
 * outcome `expired` (taklif muddati / keyingi haydovchiga o'tish / ekrandan
 * chiqish) yoki `cancelled` (kutishda bekor). Avval ilova buni o'zi qilib,
 * BEGONA haydovchining drivers/schedules/queue hujjatlariga yozardi.
 * Trip allaqachon `accepted` bo'lsa hech narsa qilmaydi va `status:
 * 'accepted'` qaytaradi — ilova `marshrutPassengerCancelAfterAccept` chaqiradi.
 */
exports.marshrutPassengerCloseOffer = functions.https.onCall(async (data, context) => {
  const callerUid = requireCallerUid(context);
  const tripId = String((data && data.tripId) || '').trim();
  const outcome = String((data && data.outcome) || '');
  if (!tripId) {
    throw new functions.https.HttpsError('invalid-argument', 'tripId required');
  }
  if (outcome !== 'expired' && outcome !== 'cancelled') {
    throw new functions.https.HttpsError('invalid-argument', 'outcome: expired | cancelled');
  }
  const tripRef = db.collection('trips').doc(tripId);
  const snap = await tripRef.get();
  if (!snap.exists) {
    throw new functions.https.HttpsError('not-found', 'Trip not found');
  }
  const trip = snap.data() || {};
  if (trip.taxiType !== 'marshrut') {
    throw new functions.https.HttpsError('failed-precondition', 'Not a marshrut trip');
  }
  // `userPhone` o'zgarmaydi — egalikni tranzaksiyadan tashqarida tekshirish yetarli.
  if (canonicalUid(String(trip.userPhone || '')) !== callerUid) {
    throw new functions.https.HttpsError('permission-denied', 'Not your trip');
  }
  const r = await closeMarshrutPendingOffer(tripRef, outcome);
  console.log(JSON.stringify({
    action: 'marshrutPassengerCloseOffer', tripId, outcome,
    result: r.closed ? 'closed' : `noop:${r.status}`,
  }));
  return { ok: true, closed: r.closed, status: r.status };
});

/** Mahalliy taksi — yo'lovchi bahosi → haydovchi o'rtacha reytingi. */
exports.marshrutPassengerCancelAfterAccept = functions.https.onCall(
    async (data, context) => {
      if (!context.auth) {
        throw new functions.https.HttpsError(
            'unauthenticated',
            'Auth required',
        );
      }
      const tripId = String(data.tripId || '').trim();
      const reason = String(data.reason || 'passenger_cancel_after_accept')
          .trim();
      if (!tripId) {
        throw new functions.https.HttpsError(
            'invalid-argument',
            'tripId required',
        );
      }

      const tripRef = db.collection('trips').doc(tripId);
      let userPhone = '';
      // Фақат сафар эгаси (йўловчи). Аввал эгалик текширилмасди: ҳар қандай
      // сессия бегона қабул қилинган сафарни бекор қилиб, ўша йўловчига
      // бекор-блок ҳисобини қўша оларди.
      const callerUid = canonicalUid(callerPhone(context));
      if (!callerUid || callerUid.length < 12) {
        throw new functions.https.HttpsError('permission-denied', 'Phone login required');
      }

      let duplicate = false;
      await db.runTransaction(async (t) => {
        const tripSnap = await t.get(tripRef);
        if (!tripSnap.exists) {
          throw new functions.https.HttpsError('not-found', 'Trip not found');
        }
        const trip = tripSnap.data() || {};
        if (trip.taxiType !== 'marshrut') {
          throw new functions.https.HttpsError(
              'failed-precondition',
              'Not a marshrut trip',
          );
        }
        if (canonicalUid(String(trip.userPhone || '')) !== callerUid) {
          throw new functions.https.HttpsError('permission-denied', 'Not your trip');
        }
        // Qayta chaqiruv (javob yo'lda yo'qolgan): yo'lovchi allaqachon bekor
        // qilgan — o'rin ikkinchi marta qaytmaydi, blok qayta sanalmaydi.
        // Ilovada endi klient fallback yo'q (2026-10-08), shuning uchun shart.
        if (trip.status === 'cancelled'
            && ['passenger', 'user'].includes(String(trip.cancelledBy || ''))) {
          duplicate = true;
          return;
        }
        if (trip.status !== 'accepted') {
          throw new functions.https.HttpsError(
              'failed-precondition',
              'Trip not accepted',
          );
        }
        userPhone = digits(trip.userPhone || '');
        const scheduleId = trip.scheduleId || '';
        const driverId = trip.acceptedDriverId || '';

        // Ўқишлар ЁЗИШДАН ОЛДИН (Firestore транзакция қоидаси). Аввал
        // сафар янгилангач жадвал/навбат ўқиларди — SDK «reads before
        // writes» билан рад этарди ва функция `scheduleId`/`driverId` бор
        // ҳар сафарда йиқиларди (илова клиент fallback'ига ўтарди).
        const schedRef = scheduleId ? db.collection('schedules').doc(scheduleId) : null;
        const queueRef = driverId ? db.collection('queue').doc(driverId) : null;
        const [schedSnapPre, queueSnapPre] = await Promise.all([
          schedRef ? t.get(schedRef) : Promise.resolve(null),
          queueRef ? t.get(queueRef) : Promise.resolve(null),
        ]);

        t.update(tripRef, {
          status: 'cancelled',
          cancelledBy: 'passenger',
          cancelReason: reason,
          cancelledAt: admin.firestore.FieldValue.serverTimestamp(),
          notifyPassengerReroute: false,
          marshrutBlockCounted: true,
        });

        if (scheduleId) {
          const schedSnap = schedSnapPre;
          if (schedSnap.exists) {
            const schedData = schedSnap.data() || {};
            const seats = Number(schedData.seats) || 1;
            const seatsLeft = Math.min(
                (Number(schedData.seatsLeft) || 0) + 1,
                seats,
            );
            t.update(schedRef, {
              seatsLeft,
              updatedAt: admin.firestore.FieldValue.serverTimestamp(),
            });
          }
        }

        if (driverId) {
          const queueSnap = queueSnapPre;
          if (queueSnap.exists) {
            const queueData = queueSnap.data() || {};
            const seats = Number(queueData.seats) || 1;
            const seatsLeft = Math.min(
                (Number(queueData.seatsLeft) || 0) + 1,
                seats,
            );
            t.update(queueRef, {
              seatsLeft,
              isActive: true,
              updatedAt: admin.firestore.FieldValue.serverTimestamp(),
            });
          }
          t.set(
              db.collection('drivers').doc(driverId),
              {
                isBusy: false,
                updatedAt: admin.firestore.FieldValue.serverTimestamp(),
              },
              { merge: true },
          );
        }

        if (userPhone.length >= 9) {
          t.set(
              db.collection('users').doc(userPhone)
                  .collection('marshrut_state').doc('active'),
              {
                status: 'cancelled',
                updatedAt: admin.firestore.FieldValue.serverTimestamp(),
              },
              { merge: true },
          );
        }
      });

      if (duplicate) {
        return { ok: true, duplicate: true };
      }

      try {
        await db.collection('marshrut_dispatch_events').add({
          tripId,
          type: 'passenger_cancel_after_accept',
          cancelledBy: 'passenger',
          cancelReason: reason,
          userPhone,
          createdAt: admin.firestore.FieldValue.serverTimestamp(),
        });
      } catch (e) {
        console.warn('marshrut dispatch event:', e.message || e);
      }

      if (userPhone.length < 9) {
        return { ok: true };
      }

      const blockResult = await applyMarshhrutCancelBlock(userPhone);
      if (blockResult.warning) {
        return {
          ok: true,
          warning: true,
          remaining: blockResult.remaining,
        };
      }
      if (blockResult.blocked) {
        return { ok: true, blocked: true };
      }
      return { ok: true };
    },
);

exports.updateDriverRating = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError(
      'unauthenticated',
      'Auth required',
    );
  }
  const { driverId, rating, tripId } = data;
  if (!driverId || !Number.isInteger(rating) || rating < 1 || rating > 5
      || !tripId) {
    throw new functions.https.HttpsError(
      'invalid-argument',
      'Invalid rating',
    );
  }
  // Фақат шу сафарнинг йўловчиси, шу сафарнинг ҳайдовчисига, бир марта.
  // Аввал ҳар қандай сессия истаган ҳайдовчига чексиз баҳо қўйиб
  // (рейтингни тушириб/кўтариб), бегона сафарга `passengerRating` ёза
  // оларди.
  const callerUid = canonicalUid(callerPhone(context));
  if (!callerUid || callerUid.length < 12) {
    throw new functions.https.HttpsError('permission-denied', 'Phone login required');
  }

  const driverRef = db.collection('drivers').doc(String(driverId));
  const tripRef = db.collection('trips').doc(String(tripId));

  await db.runTransaction(async (t) => {
    const [snap, tripSnap] = await Promise.all([t.get(driverRef), t.get(tripRef)]);
    if (!tripSnap.exists) {
      throw new functions.https.HttpsError('not-found', 'Trip not found');
    }
    const trip = tripSnap.data() || {};
    if (canonicalUid(String(trip.userPhone || '')) !== callerUid) {
      throw new functions.https.HttpsError('permission-denied', 'Not your trip');
    }
    const tripDriver = canonicalUid(String(trip.acceptedDriverId || trip.driverId || ''));
    if (!tripDriver || tripDriver !== canonicalUid(String(driverId))) {
      throw new functions.https.HttpsError('permission-denied', 'Driver mismatch');
    }
    if (trip.passengerRating != null) return; // бир марта (идемпотент)
    if (!snap.exists) return;

    const d = snap.data();
    const totalRatings = (d.totalRatings ?? 0) + 1;
    const ratingSum = (d.ratingSum ?? 0) + rating;
    const avgRating = Math.round((ratingSum / totalRatings) * 10) / 10;

    t.update(driverRef, {
      totalRatings,
      ratingSum,
      avgRating,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });

    t.update(tripRef, {
      passengerRating: rating,
      ratedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  });

  return { ok: true };
});

// ─────────────────────────────────────────────────────────────────────
// Marshrut yo'nalish narxi (flat, bir o'rin) — "birinchi haydovchi
// belgilaydi, qolganlar o'zgartira olmaydi, faqat admin tahrirlaydi".
//   marshrut_route_prices/{routeKey}  (routeKey = `${from}|${to}`)
//   seedMarshrutRoutePrice      — haydovchi: narx yo'q bo'lsa seed (bir marta),
//                                 bor bo'lsa o'z schedule/queue'siga ko'zgu.
//   adminSetMarshrutRoutePrice  — admin/finance: tahrir + faol reyslarga tarqatish.
// schedules.price / queue.price — faqat shu CF yozadi (fare manbai).
// ─────────────────────────────────────────────────────────────────────

const MARSHRUT_PRICE_CAP = 1000000;

function marshrutRouteKey(from, to) {
  return `${String(from || '').trim()}|${String(to || '').trim()}`;
}

exports.seedMarshrutRoutePrice = functions.https.onCall(async (data, context) => {
  const callerUid = requireCallerUid(context);
  const scheduleId = String((data && data.scheduleId) || '').trim();
  const proposed = Math.trunc(Number((data && data.price) || 0));
  if (!scheduleId) {
    throw new functions.https.HttpsError('invalid-argument', 'scheduleId kerak');
  }

  const schedRef = db.collection('schedules').doc(scheduleId);
  const result = await db.runTransaction(async (tx) => {
    const schedSnap = await tx.get(schedRef);
    if (!schedSnap.exists) {
      throw new functions.https.HttpsError('not-found', 'Reys topilmadi');
    }
    const sched = schedSnap.data() || {};
    if (canonicalUid(sched.driverId) !== callerUid) {
      throw new functions.https.HttpsError('permission-denied', 'Faqat reys egasi');
    }
    if ((sched.taxiType || '') !== 'marshrut') {
      throw new functions.https.HttpsError('failed-precondition', 'Faqat marshrut');
    }
    const from = sched.from || '';
    const to = sched.to || '';
    const routeKey = marshrutRouteKey(from, to);
    const routeRef = db.collection('marshrut_route_prices').doc(routeKey);
    const routeSnap = await tx.get(routeRef);

    let price;
    let seeded = false;
    if (routeSnap.exists && Number((routeSnap.data() || {}).price) > 0) {
      // Mavjud — o'zgartirilmaydi, faqat ko'zgu.
      price = Math.trunc(Number(routeSnap.data().price));
    } else {
      // Birinchi haydovchi — seed.
      if (!Number.isInteger(proposed) || proposed <= 0 ||
          proposed > MARSHRUT_PRICE_CAP) {
        throw new functions.https.HttpsError(
            'invalid-argument', 'Narx 0 dan katta va haqiqiy bo\'lsin');
      }
      price = proposed;
      seeded = true;
      tx.set(routeRef, {
        from,
        to,
        price,
        setByDriverId: callerUid,
        setByName: sched.driverName || '',
        lockedByAdmin: false,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      }, {merge: true});
    }

    // Ko'zgu: schedule + queue (fare manbai).
    tx.set(schedRef,
        {price, updatedAt: admin.firestore.FieldValue.serverTimestamp()},
        {merge: true});
    tx.set(db.collection('queue').doc(callerUid),
        {price, updatedAt: admin.firestore.FieldValue.serverTimestamp()},
        {merge: true});
    return {price, seeded, routeKey};
  });

  return {ok: true, ...result};
});

exports.adminSetMarshrutRoutePrice = functions.https.onCall(
    async (data, context) => {
      const callerUid = await requireCallerRoles(
          context, ['admin', 'superadmin', 'finance'],
          'Admin/finance role required');
      const from = String((data && data.from) || '').trim();
      const to = String((data && data.to) || '').trim();
      const price = Math.trunc(Number((data && data.price) || 0));
      if (!from || !to) {
        throw new functions.https.HttpsError('invalid-argument', 'from/to kerak');
      }
      if (!Number.isInteger(price) || price <= 0 || price > MARSHRUT_PRICE_CAP) {
        throw new functions.https.HttpsError('invalid-argument', 'Narx noto\'g\'ri');
      }
      const routeKey = marshrutRouteKey(from, to);
      await db.collection('marshrut_route_prices').doc(routeKey).set({
        from,
        to,
        price,
        lockedByAdmin: true,
        lastEditedBy: await actorAlias.aliasOf(callerUid), // S2 (эга 2026-12-15): оммавий нархда тахаллус
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      }, {merge: true});

      // Faol reyslar + navbatga tarqatish.
      let propagated = 0;
      const schedSnap = await db.collection('schedules')
          .where('taxiType', '==', 'marshrut')
          .where('isActive', '==', true)
          .where('from', '==', from)
          .where('to', '==', to)
          .get();
      const batch = db.batch();
      schedSnap.forEach((doc) => {
        batch.set(doc.ref,
            {price, updatedAt: admin.firestore.FieldValue.serverTimestamp()},
            {merge: true});
        const driverId = canonicalUid((doc.data() || {}).driverId);
        if (driverId) {
          batch.set(db.collection('queue').doc(driverId),
              {price, updatedAt: admin.firestore.FieldValue.serverTimestamp()},
              {merge: true});
        }
        propagated += 1;
      });
      await batch.commit();

      return {ok: true, routeKey, price, propagated};
    });

// ─────────────────────────────────────────────────────────────────────
// Entertainment — yuklangan video avtomat 720p'ga siqiladi (ffmpeg).
//   Trigger: Storage finalize (2-avlod / Eventarc — .firebasestorage.app uchun).
//   Faqat `entertainment/*.mp4`. Loop oldini olish: `transcoded` metadata flag.
//   Natija: o'sha path ustiga 720p yoziladi + catalog.downloadUrl yangilanadi.
// ─────────────────────────────────────────────────────────────────────
const {onObjectFinalized} = require('firebase-functions/v2/storage');

exports.transcodeEntertainmentVideo = onObjectFinalized(
    fnCaps.heavyV2({
      bucket: 'master-taxi-gurlan.firebasestorage.app',
      region: 'us-central1',
      memory: '4GiB',
      timeoutSeconds: 540,
      cpu: 2,
    }),
    async (event) => {
      const object = event.data;
      const name = object.name || '';
      if (!name.startsWith('entertainment/') || !name.endsWith('.mp4')) {
        return;
      }
      // Loop guard — biz qayta yuklagan (siqilgan) fayl.
      const meta = object.metadata || {};
      if (meta.transcoded === 'true') {
        return;
      }

      const os = require('os');
      const path = require('path');
      const fs = require('fs');
      const {spawnSync} = require('child_process');
      const ffmpegPath = require('ffmpeg-static');

      const bucketName = object.bucket;
      const bucket = admin.storage().bucket(bucketName);
      const videoId = path.basename(name, '.mp4');
      const tmpIn = path.join(os.tmpdir(), `${videoId}_in.mp4`);
      const tmpOut = path.join(os.tmpdir(), `${videoId}_720.mp4`);

      try {
        await bucket.file(name).download({destination: tmpIn});

        try {
          fs.chmodSync(ffmpegPath, 0o755);
        } catch (_) {}

        // 720p (kichikni kattalashtirmaymiz), H.264 + faststart (stream uchun).
        const res = spawnSync(ffmpegPath, [
          '-i', tmpIn,
          '-vf', 'scale=-2:\'min(720,ih)\'',
          '-c:v', 'libx264',
          '-preset', 'veryfast',
          '-crf', '26',
          '-c:a', 'aac',
          '-b:a', '128k',
          '-movflags', '+faststart',
          '-y', tmpOut,
        ], {stdio: 'inherit', maxBuffer: 64 * 1024 * 1024});

        if (res.status !== 0 || !fs.existsSync(tmpOut)) {
          console.error('ffmpeg failed', res.status, res.error);
          return;
        }

        const token = crypto.randomUUID();
        await bucket.upload(tmpOut, {
          destination: name,
          metadata: {
            contentType: 'video/mp4',
            metadata: {
              transcoded: 'true',
              firebaseStorageDownloadTokens: token,
            },
          },
        });

        const encoded = encodeURIComponent(name);
        const url = `https://firebasestorage.googleapis.com/v0/b/${bucketName}` +
            `/o/${encoded}?alt=media&token=${token}`;

        await db.collection('entertainment_catalog').doc(videoId).set({
          downloadUrl: url,
          transcoded: true,
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        }, {merge: true});
      } catch (e) {
        console.error('transcodeEntertainmentVideo error:', e);
      } finally {
        try {
          if (fs.existsSync(tmpIn)) fs.unlinkSync(tmpIn);
        } catch (_) {}
        try {
          if (fs.existsSync(tmpOut)) fs.unlinkSync(tmpOut);
        } catch (_) {}
      }
    });

// ─────────────────────────────────────────────────────────────────────
// TV Market — yangi/yangilangan klip videosidan 720p+480p variant.
//   Trigger: Firestore onCreate/onUpdate `tv_clips/{clipId}` — Storage
//   finalize EMAS. Sabab: klient avval videoni Storage'ga yuklaydi,
//   Firestore hujjatini FAQAT shundan keyin `.add()` bilan (avto-ID)
//   yaratadi — Storage trigger paytida hali hech qanday Firestore
//   hujjat yo'q, uni topib bo'lmaydi. Hujjatning o'zi (`videoUrl`
//   allaqachon yozilgan holda) yagona ishonchli trigger nuqtasi.
//   Original `videoUrl`/fayl o'zgarishsiz qoladi (entertainment
//   funksiyasidan farqli — u yerda joy ustiga yoziladi); variantlar
//   alohida `tv_clip_variants/{clipId}/{quality}.mp4` yo'lida
//   saqlanadi. Xato bo'lsa `processingStatus: 'error'` — klient
//   `TvClip.urlForQuality()` avtomatik asl `videoUrl`ga qaytadi.
// ─────────────────────────────────────────────────────────────────────
// maxrate/bufsize — T1 SPIKE'da (`HLS_SPIKE_RENDITIONS`) sinalgan qiymatlar:
// CRF o'rtacha bitrate'ni tanlaydi, bular esa faqat yuqori chegara qo'yadi —
// murakkab sahnada bitrate cheksiz ko'tarilib, zaif tarmoqda burst-buffering
// keltirib chiqarmasligi uchun.
//
// 360p — `TvNetworkQualityService.preferredQuality()` zaif/nomaʼlum
// ulanishda aynan shu kalitni so'raydi (client kodi bunga ilgaridan tayyor
// edi), lekin bu yerda mavjud emas edi — natijada `videoVariants['360p']`
// topilmay, eng zaif tarmoqdagi foydalanuvchi xom, siqilmagan asl faylga
// (`videoUrl`) qaytardi. Shu qatorni qo'shish o'sha mos kelmaslikni tuzatadi.
// Видео/HLS объектлари учун кэш сарлавҳаси энди `tv_clip_output.js` да
// (`TV_CLIP_CACHE_CONTROL`) — уни иккала backend ҳам ўша ердан қўяди.
//
// Қиймат ўзгармади: `public, max-age=31536000, immutable`. Firebase
// Storage'нинг стандарти — `private, max-age=0`: ҳеч бир CDN ёки оралиқ
// кэш сақлай олмайди, яъни ҳар сегмент ҳар кўришда us-central1'дан
// тортилади. `immutable` бу ерда ХАВФСИЗ, чунки ҳар transcode ЎЗ
// йўлига ёзади (`{runId}`) — эски URL эски файлга кўрсатиб тураверади.

// ─────────────────────────────────────────────────────────────────────
// ПОҒОНА ҚИСҚА ҚИРРА (short edge) БЎЙИЧА ЎЛЧАНАДИ, БАЛАНДЛИК БЎЙИЧА ЭМАС.
//
// Аввал `scale=-2:'min(720,ih)'` эди — яъни БАЛАНДЛИК чегараланарди. Бу
// горизонтал видео учун тўғри, лекин AVAGram — ВЕРТИКАЛ лента: манба
// 720×1280 бўлади (клиент `Res1280x720Quality` = `atMost(720,1280)`).
// Ўшанда ih=1280 → баландлик 720 га тушади ва КЕНГЛИК 405 пикселгача
// қисқаради. Яъни «720p» деб номланган энг юқори поғона амалда 406×720,
// «360p» эса 202×360 эди.
//
// Қурилмада ўлчанди (TECNO LH7n, `dumpsys media.metrics`, 2026-09-26):
// барча клиплар 202×360 декодланган — 1080 пиксел кенгликдаги экранга
// 5.3 баравар чўзилган. Расмнинг хиралиги айнан шундан.
//
// Қуйидаги ифода қисқа қиррани чегаралайди ва ориентацияни ҳисобга
// олади (локал ўлчов, ffmpeg 6.1.1):
//   портрет 720×1280 → 720×1280 / 480×854 / 360×640
//   ландшафт 1280×720 → 1280×720 / 854×480 / 640×360
//   квадрат  600×600  → 600×600  / 480×480 / 360×360
// `min()` туфайли ҳеч қачон КАТТАЛАШТИРМАЙДИ (кичик манба ўз ўлчамида
// қолади), `-2` эса ўлчамни жуфт сақлайди (h264 учун шарт).
//
// maxrate — энди 3.15 баравар кўп пикселга мос: 406×720 (292k пиксел)
// ўрнига 720×1280 (922k пиксел). Эски 2140k шу ўлчамда етарли эмас эди.
function tvClipScaleExpr(shortEdge) {
  return `scale=w='if(gt(iw,ih),-2,min(${shortEdge},iw))':` +
      `h='if(gt(iw,ih),min(${shortEdge},ih),-2)'`;
}

// Поғона ВЕРСИЯСИ — клип ҳужжатига `variantLadder` бўлиб ёзилади.
//
// Нима учун керак: поғона ўзгарганда мавжуд клипларни қайта transcode
// қилиш КЕРАК, лекин буни `videoVariants` таркибига қараб билиб
// бўлмайди — калитлар ('720p'/'480p'/'360p') ўша-ўша қолади, фақат
// уларнинг ичидаги ҳақиқий ўлчам ўзгаради. Версия белгиси
// `tools/backfill_tv_clip_variants.js` га «бу клип эски поғонада» деб
// аниқ айтади.
//
//   1 — баландлик бўйича (`scale=-2:'min(H,ih)'`), CRF 26. Вертикал
//       клипда амалда 406×720 / 270×480 / 202×360.
//   2 — қисқа қирра бўйича ([tvClipScaleExpr]), поғонага боғлиқ CRF.
//       Вертикал клипда 720×1280 / 480×854 / 360×640.
//   3 — 2 билан бир хил ЎЛЧАМ, лекин энг паст поғона қаттиқ
//       чегараланган (maxrate 800k→600k, CRF 26→27). Сабаби: v2 да
//       ўлчанган пол 946 kbps чиққан — эски полдан 3.5 баравар оғир,
//       яъни заиф тармоқ ҳимояси йўқолган эди.
const TV_CLIP_LADDER_VERSION = 3;

// ЭНГ ПАСТ поғона — «хавфсизлик поли», у ерда мақсад сифат эмас,
// УЗИЛМАСЛИК. Биринчи ўлчовда (2026-09-26, backfill қилинган 3 клип)
// CRF 26 + maxrate 800k да у ўртача 946 kbps чиқди — эски 202×360
// поғонасидан (≈270 kbps) 3.5 баравар оғир. Ўлчам ўсиши (202×360 →
// 360×640) керак эди, лекин полни бунчалик оғирлаштириш заиф тармоқда
// айнан биз тузатмоқчи бўлган қотишни қайтариб келарди.
//
// Шунинг учун пол қаттиқ чегараланади: maxrate 600k. 360×640 @ 600 kbps
// ҳамон эски полдан анча тиниқ (пиксел сони 3.2 баравар кўп), лекин
// трафиги унга яқин қолади.
const TV_CLIP_VARIANT_SPECS = [
  {key: '720p', shortEdge: 720, crf: '23', maxrate: '3000k', bufsize: '4500k'},
  {key: '480p', shortEdge: 480, crf: '24', maxrate: '1500k', bufsize: '2250k'},
  {key: '360p', shortEdge: 360, crf: '27', maxrate: '600k', bufsize: '900k'},
];

// В-4 2-босқич (2026-09-18): пастдаги асосий pass БАРЧА вариантларни
// (720p+480p+360p) БИТТА ffmpeg чақируви (`filter_complex split`) билан
// ишлаб чиқаради — манба бир марта декодланиб, УЧАЛАСИ БИРГА тугайди.
// Демак "360p'ни олдин тайёрлаш" ғояси `TV_CLIP_VARIANT_SPECS` тартибини
// ўзгартириш билан ЕЧИЛМАЙДИ (encode вақти барибир бир пайтда тугайди,
// фарқ фақат keyingi upload tsiklidagi bir necha soniyalik navbatda) —
// шунинг учун [fastTrack360pIfPossible] орқали АЛОҲИДА, тезкор,
// ФАҚАТ-360p pass қўшилди: асосий (синалган, юқорида, ўзгартирилмаган)
// pass'дан олдин ишга тушади ва натижани Firestore'га дарҳол ёзади.
const TV_CLIP_FAST_360P_SPEC =
    {shortEdge: 360, crf: '27', maxrate: '600k', bufsize: '900k'};

/**
 * В-4 2-босқич: асосий (720p+480p+360p) БИТТА-pass'дан ОЛДИН, фақат
 * 360p'ни тезкор кодлаб, Firestore'га ДАРҲОЛ ёзади — фойдаланувчи тўлиқ
 * pipeline (барча сифат) тугашини кутмасдан томоша қила олади
 * (YouTube/TikTok'нинг progressive availability усули).
 *
 * ATAYLAB ALOHIDA, QO'SHIMCHA pass (manba yana bir marta dekodlanadi —
 * arzon, chunki faqat bitta past sifatga kodlash kerak): asosiy, sinalgan
 * pass'ga (pastda) HECH QANDAY o'zgartirish kiritilmaydi. Xato bo'lsa
 * butunlay e'tiborsiz qoldiriladi (best-effort) — asosiy pipeline baribir
 * 360p'ni qayta ishlab chiqaradi va yakuniy `clipRef.update` orqali
 * to'liq almashtiradi (pastga qarang). Alohida Storage yo'li
 * (`360p_fast.mp4`, asosiy pipeline'ning `360p.mp4`sidan farqli) —
 * asosiy pass hali faol tomosha qilinayotgan fast-track faylni tasodifan
 * ustidan yozib, uning download token'ini bekor qilib qo'ymasligi uchun.
 * Klip o'chirilganda `tv_clip_variants/{clipId}/` prefiksi bilan birga
 * bu ham tozalanadi (qarang: `onTvClipDeleted`).
 */
/**
 * УЛАШИШ нусхаси — устига AVA сув белгиси босилган алоҳида файл
 * (`tv_clip_variants/{clipId}/share.mp4`, `videoVariants.share`).
 *
 * НЕГА АЛОҲИДА: сув белгиси ИЛОВА ИЧИДА кўринмаслиги керак (эга қарори,
 * 2026-09-24) — лента ва Home карта одатдаги 720/480/360 вариантларини
 * ижро этади, белги эса фақат ташқарига чиқадиган нусхада бўлади:
 * ижтимоий тармоқ кросс-постинги ва фойдаланувчининг улашиши.
 *
 * Асосий pass'га ТЕГИЛМАЙДИ: манба сифатида тайёр 720p олинади (хом файл
 * қайта декодланмайди) ва хато бўлса бутунлай эътиборсиз қолдирилади —
 * `share` бўлмаса, улашиш 720p'га қайтади.
 *
 * Жойлашуви — ЮҚОРИ-ЎНГ: Instagram Reels ўзининг подпись/тугмаларини
 * пастга ва ўнг-пастга жойлайди, у ерда белги бекитилиб қоларди.
 */
const TV_CLIP_WATERMARK_WIDTH = 0.20; // кадр кенглигининг улуши
const TV_CLIP_WATERMARK_PAD = 0.035; // четдан чекинма (кенгликка нисбатан)
const TV_CLIP_WATERMARK_ALPHA = 0.88;

async function renderShareCopyIfPossible(
    clipId, srcMp4, output, ffmpegPath, secsSince, runId) {
  const os = require('os');
  const path = require('path');
  const fs = require('fs');
  const {spawnSync} = require('child_process');

  const logo = path.join(__dirname, 'assets', 'ava_logo_mark.png');
  if (!srcMp4 || !fs.existsSync(srcMp4) || !fs.existsSync(logo)) return '';

  const tmpOut = path.join(os.tmpdir(), `${clipId}_share.mp4`);
  try {
    const t = Date.now();
    // scale2ref — белги ЎЛЧАМИ кадр кенглигига боғланади, шунда тик ва
    // горизонтал видеода ҳам нисбати бир хил кўринади.
    const fc =
        `[1:v][0:v]scale2ref=w=main_w*${TV_CLIP_WATERMARK_WIDTH}:h=-1[wm][base];` +
        `[wm]format=rgba,colorchannelmixer=aa=${TV_CLIP_WATERMARK_ALPHA}[wmx];` +
        `[base][wmx]overlay=W-w-(W*${TV_CLIP_WATERMARK_PAD}):` +
        `(W*${TV_CLIP_WATERMARK_PAD})[vout]`;
    const res = spawnSync(ffmpegPath, [
      '-y',
      '-i', srcMp4,
      '-i', logo,
      '-filter_complex', fc,
      '-map', '[vout]',
      // `?` — овозсиз клип бутун қадамни йиқитмаслиги учун.
      '-map', '0:a?',
      '-c:v', 'libx264',
      '-preset', 'veryfast',
      // Манба — тайёр 720p варианти (энди вертикал клипда ҳақиқий
      // 720×1280). Бу нусха ТАШҚАРИГА чиқади (Instagram/YouTube, улашиш),
      // шунинг учун CRF юқори поғонаники билан бир хил: 26 да иккинчи
      // авлод кодлаш кўзга ташланадиган даражада бузарди.
      '-crf', '23',
      // Овоз аллақачон биз кодлаган AAC — қайта кодлаш шарт эмас.
      '-c:a', 'copy',
      '-movflags', '+faststart',
      tmpOut,
    ], {stdio: 'pipe', maxBuffer: 32 * 1024 * 1024});

    console.log(
        `tv clip ${clipId} timing: share ${secsSince(t)}s (exit ${res.status})`);
    if (res.status !== 0 || !fs.existsSync(tmpOut) ||
        fs.statSync(tmpOut).size <= 0) {
      return '';
    }

    return await output.upload(
        tmpOut,
        {clipId, runId, kind: 'variant', name: 'share.mp4'},
        'video/mp4');
  } catch (e) {
    console.error(`tv clip ${clipId} share copy:`, e.message || e);
    return '';
  } finally {
    try {
      if (fs.existsSync(tmpOut)) fs.unlinkSync(tmpOut);
    } catch (_) {}
  }
}

async function fastTrack360pIfPossible(
    clipId, clipRef, tmpIn, output, ffmpegPath, secsSince, runId,
    maxSeconds = TV_CLIP_MAX_SECONDS) {
  const os = require('os');
  const path = require('path');
  const fs = require('fs');
  const {spawnSync} = require('child_process');
  const tmpOut = path.join(os.tmpdir(), `${clipId}_fast360.mp4`);
  try {
    const t = Date.now();
    const spec = TV_CLIP_FAST_360P_SPEC;
    const res = spawnSync(ffmpegPath, [
      '-y',
      '-t', String(maxSeconds),
      '-i', tmpIn,
      '-vf', tvClipScaleExpr(spec.shortEdge),
      '-c:v', 'libx264',
      '-preset', 'veryfast',
      '-crf', spec.crf,
      '-maxrate', spec.maxrate,
      '-bufsize', spec.bufsize,
      '-force_key_frames',
      `expr:gte(t,n_forced*${TV_CLIP_HLS_SEGMENT_SECONDS})`,
      '-sc_threshold', '0',
      '-c:a', 'aac',
      '-b:a', '128k',
      '-movflags', '+faststart',
      tmpOut,
    ], {stdio: 'inherit', maxBuffer: 32 * 1024 * 1024});
    console.log(
        `tv clip ${clipId} timing: fast360 ${secsSince(t)}s ` +
        `(exit ${res.status})`);
    if (res.status !== 0 || !fs.existsSync(tmpOut) ||
        fs.statSync(tmpOut).size <= 0) {
      return;
    }

    const url = await output.upload(
        tmpOut,
        {clipId, runId, kind: 'variant', name: '360p_fast.mp4'},
        'video/mp4');

    await clipRef.update({
      'videoVariants.360p': url,
      processingStatus: 'ready',
    });
    console.log(
        `tv clip ${clipId}: fast360 тайёр, processingStatus эрта ` +
        `'ready' қилинди`);
  } catch (e) {
    console.error(
        'fastTrack360pIfPossible хато (асосий pipeline учун аҳамиятсиз):',
        clipId, e.message || e);
  } finally {
    try {
      if (fs.existsSync(tmpOut)) fs.unlinkSync(tmpOut);
    } catch (_) {}
  }
}

// Клип давомийлигининг ягона авторитетли чегараси — вариантлар шу
// қийматда кесилади.
//
// 600с (10 дақиқа) — тахмин эмас, ўлчовдан чиққан рақам. 2-авлодда
// (4GiB, 2 vCPU) 180 сониялик клип бутун занжирни 24.7 сонияда
// тугатди: download 1.4s, ffmpeg 20.8s, upload 0.7s, hls 1.1s —
// 540с бюджетнинг 4.6%и. 600с га чизиқли ўтказилса ~80с; оғир
// манбада (ўлчанган энг оғири — секундига ~0.5MB) ҳам ~240с, яъни
// бюджетнинг ярмидан кам.
//
// Клиент томондаги жуфти: `tvClipMaxUploadSeconds`
// (lib/features/tv_market/models/tv_clip.dart) — иккиси мос туриши
// шарт, буни тест текширади.
const TV_CLIP_MAX_SECONDS = 600;

// Таом видеоси (`restaurant_item`) учун қисқароқ чегара — 60с (эга, 2026-10-19). Чегара клипнинг
// ўз `linkKind`идан олинади (`tv_clip_limits.js`); клиент жуфти: `tvClipItemMaxUploadSeconds`.
const {tvClipMaxSecondsFor, isProductVideoClip} = require('./tv_clip_limits');
const {parseFfmpegDurationSeconds} = require('./product_video');

// HLS сегментининг узунлиги. Лентада энг муҳими биринчи кадр тезлиги,
// шунинг учун қисқа сегмент афзал — плеер камроқ маълумот юклаб
// бошлайди. Айнан шу қиймат кодлашда ҳам ишлатилади
// (`-force_key_frames`): сегмент фақат keyframe'дан бошлана олади.
//
// В-4 1-босқич (2026-09-18, Instagram тадқиқоти асосида): 4 → 3 сония.
// ЭСЛАТМА: фақат ШУ ЎЗГАРИШДАН КЕЙИН transcode қилинадиган (янги ёки
// backfill'ланган) клипларга таъсир қилади — мавжудлари эски 4s'да
// қолади (manifest қайта ясалмагунча). Клиент томонида мос қиймат:
// `TvMarketFeedScreen._prefetchHealthyAhead`.
const TV_CLIP_HLS_SEGMENT_SECONDS = 3;

const {storagePathFromUrl, tvClipOwnedStoragePathAsync} = require('./tv_clip_media_path');
const {ownedStoragePath} = require('./owned_storage_path');

// Телефонсиз юклаш папкаси (эга 2026-12-15): клип эгаси телефони → Firebase Auth uid (`tv_clips_u/<uid>/` эгалиги).
// Фақат файл шу папкада бўлса чақирилади (`tvClipOwnedStoragePathAsync`). Топилмаса/хато — '' (тегилмайди).
async function tvOwnerAuthUid(phone) {
  const d = canonicalUid(phone);
  if (!d) return '';
  try {
    return (await admin.auth().getUserByPhoneNumber(`+${d}`)).uid || '';
  } catch (_) {
    return '';
  }
}

// Битта клип икки марта transcode қилинмаслиги учун атомар «банд
// қилиш». 1→2-авлод миграцияси даврида эски (v1) ва янги (V2)
// триггерлар бир вақтда deploy қилинган бўлади ва иккаласи ҳам
// ишга тушади — транзакция фақат биттасини ўтказади.
//
// Банд қилиш АЙНАН шу `videoUrl` учун: шунда видео алмаштирилганда
// (`onTvClipVideoReplaced`) янги URL учун иш қайтадан бошланади,
// хато билан тугаган клип эса қайта уриниб кўрилади.
async function claimTvClipTranscode(clipRef, videoUrl) {
  try {
    return await db.runTransaction(async (tx) => {
      const snap = await tx.get(clipRef);
      if (!snap.exists) return false;
      const d = snap.data() || {};
      const done = d.processingStatus === 'processing' ||
          d.processingStatus === 'ready';
      if (d.processedVideoUrl === videoUrl && done) return false;
      tx.update(clipRef, {
        processingStatus: 'processing',
        processedVideoUrl: videoUrl,
      });
      return true;
    });
  } catch (e) {
    console.error('claimTvClipTranscode failed:', clipRef.id, e.message || e);
    return false;
  }
}

// Тайёр MP4 вариантларини HLS'га пакетлайди.
//
// Бу ҚАЙТА КОДЛАШ ЭМАС — `-c copy`, фақат контейнер MP4'дан MPEG-TS'га
// алмашади, шунинг учун деярли текин ва 540с бюджетга сезиларли
// таъсир қилмайди. Кодлаш босқичида keyframe'лар аллақачон
// `TV_CLIP_HLS_SEGMENT_SECONDS` да мажбурланган, шунинг учун сегмент
// чегаралари аниқ жойга тушади.
//
// `single_file` — калит нуқта: ҳар вариант учун юзлаб `.ts` эмас,
// БИТТА файл чиқади, playlist эса унинг ичидаги диапазонларга
// (`EXT-X-BYTERANGE`) ишора қилади. Сабаби — Firebase Storage'да ҳар
// объектнинг ўз token'и бўлади ва playlist'даги нисбий йўллар
// ишламайди: ҳар сегментни алоҳида юклаб, URL'ини playlist'га ёзиш
// керак бўларди. 10 дақиқалик клипда бу 200 та кетма-кет юклаш —
// бюджетнинг катта қисми. `single_file` билан 5 та объект: 2 `.ts`,
// 2 вариант playlist ва 1 master.
//
// Хатолик бўлса '' қайтаради — HLS қўшимча, мажбурий эмас: клип
// MP4 вариантлари билан барибир чоп этилаверади.
async function packageTvClipHls(clipId, output, mp4ByQuality, runId) {
  const os = require('os');
  const path = require('path');
  const fs = require('fs');
  const {spawnSync} = require('child_process');
  const ffmpegPath = require('ffmpeg-static');

  const workDir = fs.mkdtempSync(path.join(os.tmpdir(), `hls_${clipId}_`));
  const put = (localPath, name, contentType) =>
    output.upload(localPath, {clipId, runId, kind: 'hls', name}, contentType);

  try {
    const streams = [];
    for (const [quality, mp4Path] of Object.entries(mp4ByQuality)) {
      const tsName = `${quality}.ts`;
      const playlistPath = path.join(workDir, `${quality}.m3u8`);
      const tsPath = path.join(workDir, tsName);

      const res = spawnSync(ffmpegPath, [
        '-y',
        '-i', mp4Path,
        '-c', 'copy',
        '-f', 'hls',
        '-hls_time', String(TV_CLIP_HLS_SEGMENT_SECONDS),
        '-hls_playlist_type', 'vod',
        '-hls_flags', 'single_file+independent_segments',
        '-hls_segment_filename', tsPath,
        playlistPath,
      ], {stdio: 'pipe', maxBuffer: 32 * 1024 * 1024});

      if (res.status !== 0 || !fs.existsSync(tsPath) ||
          !fs.existsSync(playlistPath)) {
        console.error(`tv clip ${clipId} hls ${quality} failed`, res.status);
        continue;
      }

      let playlist = fs.readFileSync(playlistPath, 'utf8');
      // Playlist'даги нисбий файл номи — абсолют, token'ли URL'га.
      const tsUrl = await put(tsPath, tsName, 'video/mp2t');
      playlist = playlist.split(tsName).join(tsUrl);
      fs.writeFileSync(playlistPath, playlist, 'utf8');

      const variantUrl = await put(
          playlistPath, `${quality}.m3u8`, 'application/vnd.apple.mpegurl');

      // BANDWIDTH — master playlist учун мажбурий ва HLS спецификацияси
      // бўйича бу ЭНГ ЮҚОРИ (peak) сегмент тезлиги, ўртача эмас. Аввал бу
      // ерда ўртача ёзиларди (умумий байт / умумий давомийлик) —
      // ExoPlayer'нинг `AdaptiveTrackSelection`и вариантни ўзи талаб
      // қиладиган тармоқдан АРЗОНроқ деб баҳолаб, мураккаб саҳнада
      // (bitrate маҳаллий равишда maxrate'га чиқканда) тортиб кета
      // олмайдиган поғонани танларди — натижада айнан ҳаракатли жойда
      // буферланиш. Ўртачаси энди AVERAGE-BANDWIDTH'га ёзилади (плеер
      // узоқ муддатли режалаш учун ўшани ишлатади).
      //
      // `single_file` HLS'да ҳар сегмент — битта файл ичидаги диапазон,
      // шунинг учун сегмент ўлчами `#EXT-X-BYTERANGE:<len>@<off>` дан
      // олинади (файлнинг ўзи битта — `statSync` фақат йиғиндини берарди).
      const extinfs = [...playlist.matchAll(/#EXTINF:([\d.]+)/g)]
          .map((m) => parseFloat(m[1]));
      const ranges = [...playlist.matchAll(/#EXT-X-BYTERANGE:(\d+)/g)]
          .map((m) => parseInt(m[1], 10));
      const totalSeconds = extinfs.reduce((s, v) => s + v, 0);
      const totalBytes = ranges.length === extinfs.length && ranges.length > 0
          ? ranges.reduce((s, v) => s + v, 0)
          : fs.statSync(tsPath).size;
      const avgBandwidth = totalSeconds > 0
          ? Math.round((totalBytes * 8) / totalSeconds)
          : 1000000;
      let peakBandwidth = avgBandwidth;
      if (ranges.length === extinfs.length) {
        for (let i = 0; i < ranges.length; i++) {
          if (extinfs[i] <= 0) continue;
          const rate = Math.round((ranges[i] * 8) / extinfs[i]);
          if (rate > peakBandwidth) peakBandwidth = rate;
        }
      }

      const probe = spawnSync(ffmpegPath, ['-i', mp4Path], {stdio: 'pipe'});
      const dim = /Video: .*?, (\d+)x(\d+)/.exec(probe.stderr.toString());

      streams.push({
        bandwidth: peakBandwidth,
        avgBandwidth,
        resolution: dim ? `${dim[1]}x${dim[2]}` : '',
        url: variantUrl,
      });
    }

    if (streams.length === 0) return '';

    // Паст сифат олдинда — плеер одатда биринчисидан бошлайди, бу
    // лентада биринчи кадргача кутишни қисқартиради.
    streams.sort((a, b) => a.bandwidth - b.bandwidth);
    const master = ['#EXTM3U', '#EXT-X-VERSION:4'];
    for (const s of streams) {
      const attrs = [`BANDWIDTH=${s.bandwidth}`];
      if (s.avgBandwidth) attrs.push(`AVERAGE-BANDWIDTH=${s.avgBandwidth}`);
      if (s.resolution) attrs.push(`RESOLUTION=${s.resolution}`);
      master.push(`#EXT-X-STREAM-INF:${attrs.join(',')}`, s.url);
    }
    const masterPath = path.join(workDir, 'master.m3u8');
    fs.writeFileSync(masterPath, master.join('\n') + '\n', 'utf8');

    return await put(
        masterPath, 'master.m3u8', 'application/vnd.apple.mpegurl');
  } catch (e) {
    console.error('packageTvClipHls error:', clipId, e.message || e);
    return '';
  } finally {
    try {
      fs.rmSync(workDir, {recursive: true, force: true});
    } catch (_) {}
  }
}

// ─────────────────────────────────────────────────────────────────────
// ҚАЙТА TRANSCODE ЭСКИ URL'НИ БЕКОР ҚИЛМАСЛИГИ КЕРАК.
//
// Аввал вариантлар ҲАР САФАР бир хил йўлга (`tv_clip_variants/{id}/
// 720p.mp4`, `tv_clip_hls/{id}/master.m3u8`) янги download token билан
// қайта юкланарди. Объект алмаштирилганда ЭСКИ TOKEN БЕКОР БЎЛАДИ, яъни
// ўша пайтда лентани очиб турган ҳар бир фойдаланувчининг URL'и 403
// бўлиб қоларди. Лента `.get()` билан бир марта юкланади (Firestore'га
// обуна йўқ), шунинг учун URL ўзи янгиланмайди ҳам — натижада
// `initialize()` 15 сония кутиб timeout билан тугайди ва экранда видео
// ўрнига муқова қотиб қолади.
//
// Қурилмада ўлчанди (2026-09-26 20:31, backfill кетаётганда):
//   [TvPlayerPool] TimeoutException after 0:00:15.000000
//   [TvPlayback] ... buffered=0ms events=0 firstFrame=5176ms
// buffered=0 — яъни ижро узилмаган; видео УМУМАН бошланмаган.
//
// Бу backfill'га хос эмас: эга ўз клипининг видеосини алмаштирганда
// (`onTvClipVideoReplacedV2`) ҳам айни шу содир бўлади.
//
// Ечим: ҳар transcode ЎЗ ЙЎЛИГА ёзади (`.../{clipId}/{runId}/...`).
// Эски URL эски файлга кўрсатиб тураверади ва ишлайверади. Йўл ҳар
// сафар янги бўлгани учун `immutable` кэш сарлавҳаси ҳам тўғри қолади
// (қаранг: [TV_CLIP_CACHE_CONTROL]) — барқарор URL'да у, аксинча,
// клиентга ЭСКИ видеони абадий кўрсатиб турарди.
//
// Тозалаш: янги transcode бошланишида, ҳужжатдаги ЖОРИЙ run'дан бошқа
// ҳамма run'лар ўчирилади. Шунда ҳар доим кўпи билан 2 авлод туради —
// жорийси (ҳужжатда) ва янги ёзилаётгани — ва ҳеч қачон томоша
// қилинаётган авлод ўчиб кетмайди.
// Қайси файл эскиргани — соф қарор, `tv_clip_runs.js` да. Натижа ҚАЕРГА
// ёзилиши ва қаердан ўчирилиши — `tv_clip_output.js` да (Firebase
// Storage ёки Cloudflare R2). Иккаласи ҳам Storage'сиз тестланади.
const {tvClipRunId} = require('./tv_clip_runs');
const {tvClipBecameApproved, tvClipContentEdited, tvClipBackfillRequested, tvClipMediaRelocated} =
  require('./tv_clip_moderation');
const {
  FirebaseStorageOutput,
  R2Output,
  createR2Client,
  r2OwnerAllowed,
  resolveClipBackend,
  purgeCdnUrls,
} = require('./tv_clip_output');

// ─────────────────────────────────────────────────────────────────────
// R2 ЧИҚИШИ — 1-ФАЗА (янги клиплар, флаг билан, DEFAULT ЎЧИҚ).
//
// Нима учун: Firebase Storage видеони us-central1'дан тўғридан-тўғри
// беради, edge кэш йўқ — ҳар кўриш тўлиқ egress ($0.12/GB). R2 олдига
// Cloudflare қўйилганда egress $0 (қаранг:
// `docs/video-architecture/cost_model.py`).
//
// ЮКЛАШ ва FFMPEG ЎЗГАРМАЙДИ: фойдаланувчи видеони ҳамон Firebase
// Storage'га юклайди, transcode ҳамон шу функцияда. Фақат ТАЙЁР натижа
// қаерга ёзилиши ўзгаради.
//
// Махфий калитлар кодда ЙЎҚ — Secret Manager'дан `process.env` орқали
// (қаранг: [TV_CLIP_TRANSCODE_V2_OPTS] даги `secrets`).
const R2_ACCOUNT_ID = 'f46b55c943977fa00d77da4e103e2dc0';
const R2_BUCKET = 'ava-video';

/**
 * R2'га ёзиладими? Иккита мустақил шарт, ИККИСИДАН БИРИ етарли:
 *   `settings/app.tvR2Output`      — умумий флаг (boolean)
 *   `server_config/tv_r2.owners`   — синов рўйхати (телефонлар массиви)
 *
 * НИМА УЧУН РЎЙХАТ `settings/app` да ЭМАС: у ҳужжатни ҳар қандай
 * клиент ўқий олади (`firestore.rules`: `match /settings/{docId}` →
 * `allow read: if docId != 'courier' && docId != 'tv_social'`). Унга
 * телефон рақамларини ёзиш уларни оммага очиб қўярди.
 *
 * `server_config/` эса қоидаларда УМУМАН эсланмаган — Firestore'да
 * мос қоидаси йўқ йўл автоматик ёпиқ (catch-all `match /{document=**}`
 * ҳам йўқ, текширилди). Admin SDK қоидалардан ўтади, клиент эса ўқий
 * олмайди. Шунинг учун `firestore.rules` га ўзгартириш КЕРАК ЭМАС.
 *
 * Рўйхат клип ЭГАСИНИНГ телефони бўйича: клип ҳужжатида `uid` йўқ
 * (қаранг: [r2OwnerAllowed]).
 *
 * Иккови ҳам бўш/false — default: ҳозирги Firebase йўли.
 * Ўқиш йиқилса ҳам false.
 * @param {string} ownerPhone клип эгасининг телефони.
 * @return {Promise<boolean>}
 */
async function tvR2OutputEnabled(ownerPhone) {
  try {
    const snap = await db.collection('settings').doc('app').get();
    if (snap.exists && (snap.data() || {}).tvR2Output === true) return true;
  } catch (e) {
    console.error('tvR2Output o\'qilmadi:', e.message || e);
    return false;
  }
  // Умумий флаг ўчиқ — энди синов рўйхати (алоҳида, ёпиқ ҳужжат).
  try {
    const snap = await db.collection('server_config').doc('tv_r2').get();
    if (!snap.exists) return false;
    return r2OwnerAllowed(ownerPhone, (snap.data() || {}).owners);
  } catch (e) {
    console.error('tv_r2 ro\'yxati o\'qilmadi:', e.message || e);
    return false;
  }
}

/**
 * @param {boolean} useR2 R2'га ёзиладими.
 * @param {object} bucket Admin SDK bucket (Firebase йўли учун).
 * @param {string} bucketName bucket номи.
 * @return {object} StorageOutput.
 * @throws {Error} R2 танланган, лекин калитлар йўқ бўлса — АТАЙИН:
 *   Firebase'га жимгина қайтиш клипларни икки жойга сочиб юборарди.
 */
function buildTvClipOutput(useR2, bucket, bucketName) {
  if (!useR2) return new FirebaseStorageOutput(bucket, bucketName);
  const accessKeyId = process.env.R2_ACCESS_KEY_ID || '';
  const secretAccessKey = process.env.R2_SECRET_ACCESS_KEY || '';
  if (!accessKeyId || !secretAccessKey) {
    throw new Error(
        'R2 tanlandi, lekin R2_ACCESS_KEY_ID / R2_SECRET_ACCESS_KEY ' +
        'Secret Manager\'da topilmadi');
  }
  return new R2Output({
    client: createR2Client({
      accountId: R2_ACCOUNT_ID,
      accessKeyId,
      secretAccessKey,
    }),
    bucket: R2_BUCKET,
  });
}

/**
 * Клипнинг МАВЖУД файллари турган жой учун output. Бу ёзиш учунгидан
 * фарқ қилиши мумкин: флаг кейин ўзгарган бўлса, эски файллар ўзи
 * ёзилган backend'да қолади (қаранг: [resolveClipBackend]).
 * @param {object} data клип ҳужжати.
 * @param {object} bucket Admin SDK bucket.
 * @param {string} bucketName bucket номи.
 * @return {object|null} StorageOutput; R2 керагу калит йўқ бўлса null.
 */
function existingTvClipOutput(data, bucket, bucketName) {
  const backend = resolveClipBackend(data);
  if (backend !== 'r2') return new FirebaseStorageOutput(bucket, bucketName);
  try {
    return buildTvClipOutput(true, bucket, bucketName);
  } catch (e) {
    console.error('existingTvClipOutput:', e.message || e);
    return null;
  }
}

/**
 * Клип ўчирилганда унинг БАРЧА тайёр файлларини йўқ қилади — қайси
 * backend'да бўлишидан қатъи назар.
 *
 * Иккала жой ҳам текширилади (фақат ҳужжатдаги белгига ишонилмайди):
 * клип Firebase'да transcode қилиниб, кейин R2'га қайта ишланган бўлиши
 * мумкин — ўшанда иккала жойда ҳам қолдиқ бор. Йўқ префиксни ўчириш
 * зарарсиз.
 *
 * R2 ҳолатида ЎЧИРИШНИНГ ЎЗИ ЕТАРЛИ ЭМАС: объектлар `immutable,
 * max-age=31536000` билан берилади, яъни Cloudflare edge уларни бир
 * йилгача беришда давом этади. Шунинг учун ўчирилганларнинг URL'лари
 * purge қилинади — акс ҳолда ўчирилган клип `video.ava-uz.com`да очиқ
 * қолаверарди.
 * @param {string} clipId клип id.
 * @param {object} data ўчирилган ҳужжат маълумоти.
 * @return {Promise<void>}
 */
async function purgeTvClipOutputs(clipId, data) {
  const bucketName = 'master-taxi-gurlan.firebasestorage.app';
  const bucket = admin.storage().bucket(bucketName);

  // 1) Firebase — доим (эски клиплар ва аралаш ҳолатлар учун).
  await new FirebaseStorageOutput(bucket, bucketName).deleteAllForClip(clipId);

  // 2) R2 — ҳужжат ўша ерни кўрсатса.
  if (resolveClipBackend(data) !== 'r2') return;
  let r2;
  try {
    r2 = buildTvClipOutput(true, bucket, bucketName);
  } catch (e) {
    // Калит йўқ — объектлар R2'да ҚОЛАДИ. Бу жимгина ўтиб кетмаслиги
    // керак: клип ўчирилган, лекин видеоси ҳамон очиқ.
    console.error(
        `tv clip ${clipId}: R2'dan O'CHIRILMADI (${e.message || e}) — ` +
        'video CDN\'da ochiq qolishi mumkin, qo\'lda tekshiring');
    return;
  }
  const urls = await r2.deleteAllForClip(clipId);
  const purged = await purgeCdnUrls(urls);
  console.log(
      `tv clip ${clipId}: R2 ${urls.length} obyekt o'chdi, ` +
      `${purged} URL edge keshdan chiqarildi`);
}

async function transcodeTvClipVideo(clipId, videoUrl) {
  const clipRef = db.collection('tv_clips').doc(clipId);
  // Манба ФАҚАТ эганинг `tv_clips/<телефон>/` папкасидан (аудит HIGH-1: бегона ёки ёпиқ
  // файлни очиқ вариантга чиқармаслик учун) — `tv_clip_media_path.js`.
  const ownerSnap = await clipRef.get();
  const owner = ownerSnap.exists ? (ownerSnap.data() || {}).ownerPhone : '';
  const srcPath = await tvClipOwnedStoragePathAsync(videoUrl, owner, tvOwnerAuthUid);
  if (!srcPath) {
    console.error('transcodeTvClipVideo: videoUrl not in owner folder (TV_CLIP_FOREIGN_PATH) for', clipId);
    return;
  }

  if (!await claimTvClipTranscode(clipRef, videoUrl)) {
    console.log(`tv clip ${clipId}: transcode allaqachon band, o'tkazib yuborildi`);
    return;
  }

  const runId = tvClipRunId();

  const os = require('os');
  const path = require('path');
  const fs = require('fs');
  const {spawnSync} = require('child_process');
  const ffmpegPath = require('ffmpeg-static');

  const bucketName = 'master-taxi-gurlan.firebasestorage.app';
  const bucket = admin.storage().bucket(bucketName);
  const tmpIn = path.join(
      os.tmpdir(), `${clipId}_in${path.extname(srcPath) || '.mp4'}`);
  const tmpOutputs = [];

  // Ҳужжат бир марта ўқилади: эгаси (флаг рўйхати учун) ва жорий run
  // (тозалаш учун) ўшандан олинади.
  let cur = {};
  try {
    const snap = await clipRef.get();
    cur = snap.exists ? (snap.data() || {}) : {};
  } catch (e) {
    console.error('transcodeTvClipVideo hujjat o\'qilmadi:', clipId,
        e.message || e);
  }

  // ЯНГИ файллар қаерга ёзилади — флаг ва/ёки эга рўйхатига қараб.
  // Қуриш йиқилса (R2 танланган, калит йўқ) клип `error` бўлади ва
  // Firebase'га ЖИМГИНА ҚАЙТИЛМАЙДИ.
  let output;
  try {
    const useR2 = await tvR2OutputEnabled(cur.ownerPhone);
    output = buildTvClipOutput(useR2, bucket, bucketName);
  } catch (e) {
    console.error('transcodeTvClipVideo chiqish:', clipId, e.message || e);
    try {
      await clipRef.update({processingStatus: 'error'});
    } catch (_) {}
    return;
  }
  console.log(`tv clip ${clipId}: chiqish backend = ${output.backend}`);

  // Эски авлодларни тозалаш — ЯНГИСИНИ ЁЗИШДАН ОЛДИН ва ҳужжатдаги
  // ЖОРИЙ run'ни сақлаб қолиб. Шунда ҳозир томоша қилинаётган авлод
  // тегилмайди, ундан олдингилари эса кетади (қаранг: юқоридаги изоҳ).
  //
  // ДИҚҚАТ: тозалаш ЭСКИ файллар турган backend'да бўлади, янги
  // ёзилаётганида эмас — флаг орада ўзгарган бўлиши мумкин.
  try {
    const liveRun = cur.variantRun || '';
    const oldOutput = existingTvClipOutput(cur, bucket, bucketName);
    if (oldOutput) {
      // Ўчирилган эски авлод edge кэшда қолиб кетмасин (R2'да ҳар
      // объект бир йилга кэшланади). Жорий тирик run тегилмагани учун
      // бу томошани узмайди — purge фақат аллақачон эскирган
      // авлодларга тегади.
      const gone = await oldOutput.cleanupOldRuns(clipId, liveRun);
      if (gone.length > 0) await purgeCdnUrls(gone);
    }
  } catch (e) {
    console.error('transcodeTvClipVideo cleanup skip:', clipId, e.message || e);
  }

  // Босқичма-босқич вақт ўлчови. Давомийлик чегарасини (ҳозир 180с)
  // тахминдан эмас, ҳақиқий рақамдан белгилаш учун: логда ҳар бир
  // босқич неча сония олгани ва манба ҳажми кўринади. 540с — бу
  // 1-авлод функциянинг абсолют максимуми, шунга қанча яқинлашаётганимиз
  // шу логдан билинади.
  const t0 = Date.now();
  const secsSince = (from) => ((Date.now() - from) / 1000).toFixed(1);

  try {
    const tDownload = Date.now();
    await bucket.file(srcPath).download({destination: tmpIn});
    const srcMb = fs.existsSync(tmpIn)
        ? (fs.statSync(tmpIn).size / 1048576).toFixed(1)
        : '?';
    console.log(
        `tv clip ${clipId} timing: download ${secsSince(tDownload)}s ` +
        `(${srcMb} MB)`);

    try {
      fs.chmodSync(ffmpegPath, 0o755);
    } catch (_) {}

    // В-4 2-босқич: асосий pass'дан олдин тезкор 360p-only preliminary
    // pass — хато бўлса ҳам асосий pipeline'га таъсир қилмайди (қаранг:
    // [fastTrack360pIfPossible] ҳужжати).
    const clipMaxSeconds = tvClipMaxSecondsFor(cur, TV_CLIP_MAX_SECONDS);
    await fastTrack360pIfPossible(
        clipId, clipRef, tmpIn, output, ffmpegPath, secsSince, runId,
        clipMaxSeconds);

    // Барча вариантлар БИТТА ffmpeg pass'да: манба бир марта
    // декодланади (`split`), кейин ҳар бир тармоқ алоҳида масштабланиб
    // ўз файлига ёзилади. Илгари ҳар вариант учун алоҳида чақирув бўлиб,
    // файл бошидан қайта-қайта декодланарди — узун клипда бу 540с
    // бюджетни бекорга ейди. (Кодлаш барибир ҳар вариант учун алоҳида —
    // тежов декодлаш ва процесс устида, икки баравар эмас.)
    const outPaths = TV_CLIP_VARIANT_SPECS.map((spec) => {
      const p = path.join(os.tmpdir(), `${clipId}_${spec.key}.mp4`);
      tmpOutputs.push(p);
      return p;
    });

    const splitLabels =
        TV_CLIP_VARIANT_SPECS.map((_, i) => `[s${i}]`).join('');
    const scaleChain = TV_CLIP_VARIANT_SPECS
        .map((spec, i) => `[s${i}]${tvClipScaleExpr(spec.shortEdge)}[v${i}]`)
        .join('; ');

    // `-t` айнан `-i`дан ОЛДИН — кириш опцияси сифатида. Шунда манба
    // ўқишнинг ўзи чегарада тўхтайди (ҳар бир чиқишга алоҳида ёзиш
    // шарт бўлмайди, ва ортиқча қисм умуман декодланмайди).
    //
    // [srcPath] — одатда `tmpIn`; ранг метадатаси тузатилган нусха
    // ишлатилса, ўша (пастга қаранг).
    const buildArgs = (srcPath) => {
      const args = [
        '-y',
        '-t', String(clipMaxSeconds),
        '-i', srcPath,
        '-filter_complex',
        `[0:v]split=${TV_CLIP_VARIANT_SPECS.length}${splitLabels}; ${scaleChain}`,
      ];
      TV_CLIP_VARIANT_SPECS.forEach((spec, i) => {
        args.push(
            '-map', `[v${i}]`,
            // `?` — овозсиз видео бутун transcode'ни йиқитмаслиги учун.
            // `filter_complex` ишлатилганда оқимлар автоматик танланмайди,
            // шунинг учун овозни ошкора map қилиш ШАРТ.
            '-map', '0:a?',
            '-c:v', 'libx264',
            '-preset', 'veryfast',
            // CRF энди поғонага боғлиқ: юқори поғона (720) кўз билан
            // кўринадиган даражада тозароқ бўлиши керак, паст поғона эса
            // заиф тармоқ учун арзон қолиши керак.
            '-crf', spec.crf,
            // CRF sifatni ushlab turadi, bular esa shiftni: murakkab sahnada
            // bitrate variantning ABR'dagi o'rnidan oshib ketmasin.
            '-maxrate', spec.maxrate,
            '-bufsize', spec.bufsize,
            // Keyframe'ларни аниқ вақтларда мажбурлаш — HLS учун шарт.
            // Вақт бўйича ифода (кадрлар сони эмас) манбанинг fps'идан
            // қатъи назар ишлайди, ва иккала вариант бир хил ифода билан
            // кодлангани учун keyframe'лари бир-бирига мос тушади —
            // сифат алмашувида (ABR) сакраш бўлмайди.
            '-force_key_frames',
            `expr:gte(t,n_forced*${TV_CLIP_HLS_SEGMENT_SECONDS})`,
            // Саҳна ўзгаришида қўшимча keyframe қўйилмасин — акс ҳолда
            // сегмент чегаралари сурилиб, вариантлар мос келмай қолади.
            '-sc_threshold', '0',
            '-c:a', 'aac',
            '-b:a', '128k',
            '-movflags', '+faststart',
            outPaths[i],
        );
      });
      return args;
    };

    const runFfmpeg = (srcPath) => spawnSync(ffmpegPath, buildArgs(srcPath),
        {stdio: 'inherit', maxBuffer: 64 * 1024 * 1024});

    const tFfmpeg = Date.now();
    let res = runFfmpeg(tmpIn);

    // Баъзи қурилма/муҳаррирлар видеони яроқсиз ранг метадатаси билан
    // ёзади. ffmpeg 7 бундай кадрни filter graph киришида рад этади:
    //   «Invalid color range» → «Error reinitializing filters» → exit 234,
    // `frame= 0` — яъни биринчи кадрдаёқ, ҳеч нарса чиқмайди.
    // (ffmpeg 6 буни ютиб юборарди, шунинг учун локал синов бу хатони
    // кўрсатмайди — фақат булутдаги 7.0.2 да чиқади.)
    //
    // Кириш опциялари (`-color_range`/`-colorspace`) бу ерда ЁРДАМ
    // БЕРМАЙДИ — текширилди: декодер кадрга барибир файлдаги қийматни
    // қўяди. Шунинг учун метадатани декодлашдан ОЛДИН, файлнинг ўзида
    // тузатамиз: `-c copy` билан қайта пакетлаш (кодлаш эмас, шунинг
    // учун деярли текин), H.264 VUI'ни `h264_metadata` орқали ва
    // контейнердаги `colr` атомини чиқиш опциялари орқали ярарли
    // қийматларга ёзиб.
    //
    // Бу фақат йиқилганда ишлайди: `tv`/`bt709` ни ҳамма манбага
    // мажбурлаш ҳақиқатан full-range (`pc`) видеонинг рангини бузарди.
    // Соғлом клиплар биринчи уринишдаёқ ўтади ва бу йўлга кирмайди.
    if (res.status !== 0) {
      console.log(
          `tv clip ${clipId}: ffmpeg exit ${res.status} — ранг метадатаси ` +
          `тузатилиб қайта уриниб кўрилмоқда`);
      const fixedIn = path.join(os.tmpdir(), `${clipId}_colorfix.mp4`);
      tmpOutputs.push(fixedIn);
      const remux = spawnSync(ffmpegPath, [
        '-y', '-i', tmpIn,
        '-c', 'copy',
        '-bsf:v', 'h264_metadata=video_full_range_flag=0:' +
            'colour_primaries=1:transfer_characteristics=1:' +
            'matrix_coefficients=1',
        '-color_range', 'tv',
        '-colorspace', 'bt709',
        '-color_primaries', 'bt709',
        '-color_trc', 'bt709',
        fixedIn,
      ], {stdio: 'inherit', maxBuffer: 32 * 1024 * 1024});
      if (remux.status === 0 && fs.existsSync(fixedIn) &&
          fs.statSync(fixedIn).size > 0) {
        res = runFfmpeg(fixedIn);
      } else {
        console.error(
            `tv clip ${clipId}: ранг тузатиш учун қайта пакетлаш йиқилди`,
            remux.status);
      }
    }

    console.log(
        `tv clip ${clipId} timing: ffmpeg ${secsSince(tFfmpeg)}s ` +
        `(exit ${res.status})`);
    if (res.status !== 0) {
      console.error(
          `tv clip ${clipId} ffmpeg failed`, res.status, res.error);
    }

    const tUpload = Date.now();
    const variants = {};
    const readyMp4 = {};
    for (let i = 0; i < TV_CLIP_VARIANT_SPECS.length; i++) {
      const spec = TV_CLIP_VARIANT_SPECS[i];
      const tmpOut = outPaths[i];
      // ffmpeg умуман йиқилган бўлса ҳам ҳар бир файл алоҳида
      // текширилади: қисман чиққан натижа бўлса, у ҳам ишга ярайди.
      if (!fs.existsSync(tmpOut) || fs.statSync(tmpOut).size <= 0) continue;
      readyMp4[spec.key] = tmpOut;

      variants[spec.key] = await output.upload(
          tmpOut,
          {clipId, runId, kind: 'variant', name: `${spec.key}.mp4`},
          'video/mp4');
    }

    console.log(
        `tv clip ${clipId} timing: upload ${secsSince(tUpload)}s, ` +
        `${Object.keys(variants).length} variant`);

    // Улашиш нусхаси (сув белгили) — best-effort, йиқилса `share` шунчаки
    // бўлмайди. Манба: тайёр 720p (йўқ бўлса 480p/360p) — HLS'га ҚЎШИЛМАЙДИ,
    // шунинг учун `readyMp4`га эмас, фақат `variants`га ёзилади.
    const shareSrc =
        readyMp4['720p'] || readyMp4['480p'] || readyMp4['360p'] || '';
    if (shareSrc) {
      const shareUrl = await renderShareCopyIfPossible(
          clipId, shareSrc, output, ffmpegPath, secsSince, runId);
      if (shareUrl) variants.share = shareUrl;
    }

    // HLS — қўшимча, мажбурий эмас. Йиқилса клип барибир MP4
    // вариантлари билан чоп этилади (`hlsUrl` бўш қолади, клиент
    // автоматик MP4'га қайтади).
    let hlsUrl = '';
    if (Object.keys(readyMp4).length > 0) {
      const tHls = Date.now();
      hlsUrl = await packageTvClipHls(clipId, output, readyMp4, runId);
      console.log(
          `tv clip ${clipId} timing: hls ${secsSince(tHls)}s ` +
          `(${hlsUrl ? 'ok' : 'yoq'})`);
    }

    console.log(
        `tv clip ${clipId} timing: JAMI ${secsSince(t0)}s / 540s budjet`);

    // Маҳсулот видеоси (эга 2026-12-07): ЧИҚИШ давомийлиги серверда ўлчанади (клиентга ишонилмайди) —
    // маҳсулот карточкасидаги «▶ 0:10» шу сондан; 10 с + толерансдан узун бўлса белги ёзилмайди
    // (`product_video.js`). Фақат маҳсулот видеосида — бошқа клипларга қўшимча иш йўқ.
    let productVideoSeconds = null;
    if (isProductVideoClip(cur)) {
      const probeSrc = readyMp4['360p'] || readyMp4['480p'] || readyMp4['720p'] || '';
      if (probeSrc) {
        try {
          const probe = spawnSync(ffmpegPath, ['-hide_banner', '-i', probeSrc],
              {encoding: 'utf8', maxBuffer: 8 * 1024 * 1024});
          const sec = parseFfmpegDurationSeconds(String(probe.stderr || ''));
          if (sec != null) productVideoSeconds = Math.round(sec * 10) / 10;
        } catch (e) {
          console.error('product video probe:', clipId, e.message || e);
        }
      }
    }

    if (Object.keys(variants).length > 0) {
      await clipRef.update({
        videoVariants: variants,
        hlsUrl,
        variantLadder: TV_CLIP_LADDER_VERSION,
        // Кейинги transcode шу run'ни «тирик» деб билади ва ўчирмайди
        // (қаранг: `tv_clip_output.js` даги `cleanupOldRuns`).
        variantRun: runId,
        // Файллар ҚАЕРДА турибди. Клип ўчирилганда ва қайта
        // transcode'да айнан шу жойдан ўчирилади — флагнинг кейинги
        // ҳолатига боғлиқ эмас (қаранг: [resolveClipBackend]).
        variantBackend: output.backend,
        processingStatus: 'ready',
        ...(productVideoSeconds != null ? {productVideoSeconds} : {}),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      if (isProductVideoClip(cur)) await productVideoSvc.syncForClip(clipId);
    } else {
      await clipRef.update({processingStatus: 'error'});
    }
  } catch (e) {
    console.error('transcodeTvClipVideo error:', clipId, e.message || e);
    try {
      await clipRef.update({processingStatus: 'error'});
    } catch (_) {}
  } finally {
    for (const f of [tmpIn, ...tmpOutputs]) {
      try {
        if (fs.existsSync(f)) fs.unlinkSync(f);
      } catch (_) {}
    }
  }
}

// ─────────────────────────────────────────────────────────────────────
// TV клип transcode триггерлари — 2-авлод (Cloud Run).
//
// Илгари булар 1-авлодда эди (`onTvClipCreated` /
// `onTvClipVideoReplaced`). Firebase функция авлодини жойида
// ўзгартиришга рухсат бермагани учун миграция «янги ном ёнма-ён →
// текшир → эскисини ўчир» тартибида қилинди; эскилари ўчирилган ва
// уларнинг коди шу ердан олиб ташланган.
//
// 540с чегараси 2-авлодда ҳам ўзгармайди (event-driven функциялар
// учун максимум) — ютуқ ресурсда: 1 vCPU ўрнига 2 ва 4GiB xotira.
// Ўлчов: 180 сониялик клип бутун занжирни 24.7с да тугатди, яъни
// бюджетнинг 4.6%и (қаранг: `TV_CLIP_MAX_SECONDS`).
// ─────────────────────────────────────────────────────────────────────
const {
  onDocumentCreated,
  onDocumentUpdated,
} = require('firebase-functions/v2/firestore');

// cpu 2 → 4: поғона қисқа қирра бўйича ўлчанадиган бўлгач (қаранг
// [tvClipScaleExpr]) вертикал клипда кодланадиган пиксел сони 3.15
// баравар ошди (406×720+270×480+202×360 → 720×1280+480×854+360×640).
//
// Локал ўлчов (бир хил машина, 90с портрет 720×1280 манба, ffmpeg
// 6.1.1, айнан шу аргументлар билан эски ва янги поғона):
//   шовқинли манба (testsrc2):  19.3с → 21.1с  (×1.10)
//   деталли манба (mandelbrot): 20.7с → 26.4с  (×1.28)
// Яъни вақт пиксел сонига ПРОПОРЦИОНАЛ ошмайди — қимматли қисм манбани
// декодлаш ва filter graph, у эса иккала ҳолатда бир хил.
//
// Демак 540с (2-авлод event-driven функция учун максимум, ўзгартириб
// бўлмайди) эски cpu=2 да ҳам етарди: ўлчанган энг оғир ҳолат ~240с
// эди, ×1.28 билан ~307с. cpu 4 — заҳира: энг узун (600с) ва энг оғир
// манбада ҳам timeout'га тушиб, клип `processingStatus: 'error'` билан
// лентадан тушиб қолмаслиги учун. Хотира 4GiB'да қолади — у ҳеч қачон
// чегара бўлмаган (ffmpeg бу ўлчамларда жуда кам хотира ейди).
const TV_CLIP_TRANSCODE_V2_OPTS = fnCaps.heavyV2({
  document: 'tv_clips/{clipId}',
  region: 'us-central1',
  memory: '4GiB',
  cpu: 4,
  timeoutSeconds: 540,
  // R2 калитлари — Secret Manager'да. Кодда ҳам, git'да ҳам ЙЎҚ.
  //   firebase functions:secrets:set R2_ACCESS_KEY_ID
  //   firebase functions:secrets:set R2_SECRET_ACCESS_KEY
  //   firebase functions:secrets:set CLOUDFLARE_API_TOKEN
  // Purge токени бу ерда ҳам керак: қайта transcode эски авлодни
  // ўчиради ва уни edge кэшдан ҳам чиқариши керак.
  // ДИҚҚАТ: учаласи мавжуд бўлмаса deploy ЙИҚИЛАДИ — ҳатто флаг ўчиқ
  // бўлса ҳам (боғлаш deploy вақтида текширилади).
  secrets: [
    'R2_ACCESS_KEY_ID',
    'R2_SECRET_ACCESS_KEY',
    'CLOUDFLARE_API_TOKEN',
  ],
});

// Клип ўчирилганда R2'дан ҳам ўчириш ва Cloudflare edge кэшини тозалаш
// керак — шунинг учун ўчириш триггерларига ҳам ўша калитлар, устига
// purge токени боғланади.
//   firebase functions:secrets:set CLOUDFLARE_API_TOKEN
//
// Zone ID секрет ЭМАС — у `tv_clip_output.js` да оддий константа
// (`CF_ZONE_ID`): панелда очиқ туради ва ўзи ҳеч нарсага рухсат
// бермайди, рухсатни фақат токен беради.
const TV_CLIP_DELETE_SECRETS = [
  'R2_ACCESS_KEY_ID',
  'R2_SECRET_ACCESS_KEY',
  'CLOUDFLARE_API_TOKEN',
];

exports.onTvClipCreatedV2 = onDocumentCreated(
    TV_CLIP_TRANSCODE_V2_OPTS,
    async (event) => {
      const data = event.data ? event.data.data() || {} : {};
      const videoUrl = data.videoUrl || '';
      if (!videoUrl) return;
      await transcodeTvClipVideo(event.params.clipId, videoUrl);
    });

exports.onTvClipVideoReplacedV2 = onDocumentUpdated(
    TV_CLIP_TRANSCODE_V2_OPTS,
    async (event) => {
      if (!event.data) return;
      const before = event.data.before.data() || {};
      const after = event.data.after.data() || {};
      // Эга 2026-12-15: сервер айни файлни телефонсиз папкага кўчирди (`mediaRelocatedAt`) — видео алмашмаган:
      // қайта модерация ҳам, қайта кодлаш ҳам йўқ (`tv_clip_moderation.tvClipMediaRelocated`).
      if (tvClipMediaRelocated(before, after)) return;
      // Аудит 2026-10-31 (MEDIUM-2/5): видео ўзгармаган, лекин тасдиқланган клипнинг
      // ном/тавсиф/муқоваси эга томонидан ўзгарди — ҚЎЛДА режимда қайта модерация
      // (пастдаги `video_replaced` шохининг айни нусхаси; transcode керак эмас).
      if (tvClipContentEdited(before, after)) {
        try {
          if (!(await moderationModes.readModeAuto(db, 'tv'))) {
            await event.data.after.ref.update({
              status: 'pending',
              moderationReason: 'content_edited',
              updatedAt: admin.firestore.FieldValue.serverTimestamp(),
            });
          }
        } catch (e) {
          console.error('onTvClipVideoReplacedV2 content re-moderation:',
              event.params.clipId, e.message || e);
        }
        return;
      }
      if (!after.videoUrl || before.videoUrl === after.videoUrl) return;
      // Тасдиқланган клип видеосини эгаси алмаштирса (`updateOwnClip`) —
      // ҚЎЛДА режимда клип қайта модерацияга тушади. Аввал у `active`
      // қолиб, янги (кўрилмаган) видео дарҳол лентага чиқарди: rules эгага
      // `status`ни тегишни тақиқлайди, демак буни фақат сервер қила олади.
      // Пуллик реклама (`ad`) — `publishTvAd` оқими, тегилмайди.
      if (after.status === 'active' && after.category !== 'ad') {
        try {
          if (!(await moderationModes.readModeAuto(db, 'tv'))) {
            await event.data.after.ref.update({
              status: 'pending',
              moderationReason: 'video_replaced',
              updatedAt: admin.firestore.FieldValue.serverTimestamp(),
            });
          }
        } catch (e) {
          console.error('onTvClipVideoReplacedV2 re-moderation:',
              event.params.clipId, e.message || e);
        }
      }
      await transcodeTvClipVideo(event.params.clipId, after.videoUrl);
    });

// Мавжуд клипларни қайта transcode қилиш (backfill) — масалан янги
// вариант поғонаси (360p) қўшилганда: эски клипларда у йўқ, ва
// `videoVariants['360p']` топилмагани учун заиф тармоқдаги фойдаланувчи
// хом файлга қайтади.
//
// Ишни АЙНАН шу ерда — булутда бажарамиз: манба ҳам, натижа ҳам
// Storage'да, шунинг учун локал скрипт видеони ўзига тортиб, қайта
// юклаши мутлақо исроф бўларди. Локал скрипт (`tools/
// backfill_tv_clip_variants.js`) фақат белги қўяди, оғир иш шу трigger'да.
//
// Белги: `backfillVariantsAt` (serverTimestamp). Ҳар сафар ЯНГИ қиймат
// ёзилганда ишга тушади — шунинг учун қайта уриниб кўриш учун шунчаки
// белгини янгилаш кифоя. `transcodeTvClipVideo` ичидаги ёзувлар шу
// ҳужжатни яна ўзгартиради, лекин белги ўзгармагани учун бу ерда
// дарҳол қайтамиз — цикл ҳосил бўлмайди.
exports.onTvClipBackfillRequested = onDocumentUpdated(
    TV_CLIP_TRANSCODE_V2_OPTS,
    async (event) => {
      if (!event.data) return;
      const before = event.data.before.data() || {};
      const after = event.data.after.data() || {};
      // AVA-002 (эга 2026-12-06): фақат Timestamp белги ва фақат у ўзгарганда — сон/матн белги
      // чексиз оғир қайта кодлашни бошламайди (`tvClipBackfillRequested`).
      if (!tvClipBackfillRequested(before, after)) {
        const m = after.backfillVariantsAt;
        if (m && typeof m.toMillis !== 'function' && m !== before.backfillVariantsAt) {
          console.warn(JSON.stringify({
            action: 'tv_clip_backfill_marker_invalid', clipId: event.params.clipId, markerType: typeof m,
          }));
        }
        return;
      }
      const videoUrl = after.videoUrl || '';
      if (!videoUrl) return;

      // `claimTvClipTranscode` аллақачон ишланган клипни ўтказиб юборади
      // (`processedVideoUrl === videoUrl` ва status ready) — backfill'да
      // эса айнан ўшани қайта ишлашимиз керак, шунинг учун банд қилиш
      // белгисини тозалаймиз.
      try {
        await event.data.after.ref.update({
          processedVideoUrl: admin.firestore.FieldValue.delete(),
        });
      } catch (e) {
        console.error('backfill claim reset failed:', event.params.clipId,
            e.message || e);
        return;
      }
      await transcodeTvClipVideo(event.params.clipId, videoUrl);
    });

// Модератор «Блоклаш» босганда (сабаб билан) — эгасига сабабини кўрсатиб
// in-app хабар. Реклама (`category == 'ad'`) бу йўлдан ўтмайди — у ҳеч
// қачон модерацияга тушмайди (🔴1/3 қарори), шунинг учун бу ерга кирмайди.
exports.onTvClipRejected = functions.runWith(fnCaps.trigger()).firestore
    .document('tv_clips/{clipId}')
    .onUpdate(async (change) => {
      const before = change.before.data() || {};
      const after = change.after.data() || {};
      if (after.status !== 'blocked' || before.status === 'blocked') return null;
      if (after.category === 'ad') return null;
      const reason = String(after.rejectReason || '').trim();
      try {
        await notifyUserInApp({
          userId: after.ownerPhone,
          title: 'Видео рад этилди',
          body: reason
              ? `«${after.title || ''}» видеосиз сабаб: ${reason}`
              : `«${after.title || ''}» видеосиз AVAGram'дан рад этилди.`,
          category: 'tv_market',
          source: 'tv_clip_moderation',
          dataType: 'tv_clip_rejected',
          screen: 'tv_market',
          extraData: {clipId: change.after.id, reason},
        });
      } catch (e) {
        console.error('[onTvClipRejected] notify', change.after.id, e);
      }
      return null;
    });

// Модератор клипни ТАСДИҚЛАГАНДА (`pending → active`) — эгасига хабар.
// Эга «текширувдан кейин чиқади» деган хабарни олган эди; тасдиқ хабарисиз
// видео ресторан/эълон саҳифасида тасодифан пайдо бўларди. Қоида соф
// функцияда (`tv_clip_moderation.js`) — реклама ва авто-тасдиқ (клип
// дарҳол `active` яратилади, ўтиш йўқ) хабар олмайди.
exports.onTvClipApproved = functions.runWith(fnCaps.trigger()).firestore
    .document('tv_clips/{clipId}')
    .onUpdate(async (change) => {
      const before = change.before.data() || {};
      const after = change.after.data() || {};
      // Маҳсулот видеоси (эга 2026-12-07): ҲАР ҚАНДАЙ ҳолат ўзгаришида (тасдиқ, рад, блок, муддат) маҳсулотдаги
      // `video` белгиси янгиланади — алоҳида tv_clips триггери очилмайди (ҳар лайк/кўришда уйғонмасин).
      if (before.status !== after.status && isProductVideoClip(after)) {
        await productVideoSvc.syncForClip(change.after.id, after);
      }
      if (!tvClipBecameApproved(before, after)) return null;
      try {
        await notifyUserInApp({
          userId: after.ownerPhone,
          title: 'Видео тасдиқланди',
          body: `«${after.title || ''}» видеонгиз AVAGram'да чиқди.`,
          category: 'tv_market',
          source: 'tv_clip_moderation',
          dataType: 'tv_clip_approved',
          screen: 'tv_market',
          extraData: {clipId: change.after.id},
        });
      } catch (e) {
        console.error('[onTvClipApproved] notify', change.after.id, e);
      }
      return null;
    });

// Клип ўчирилганда унинг БАРЧА файллари кетади: асл юклама, постер,
// тайёр вариантлар, HLS ва (R2 ҳолатида) edge кэш.
//
// ИЛГАРИ АСЛ ЮКЛАМА ҚОЛИБ КЕТАРДИ. Бу ерда фақат тайёр натижалар
// ўчирилар эди, фойдаланувчи юклаган хом файл эса (`videoUrl`, ўртача
// 20–80 MB) Storage'да АБАДИЙ қоларди. У фақат «Кун янгиликлари» 48
// соатда тугаганда (`expireTvContent` → шу функция) ўчарди — яъни
// фойдаланувчи ўз клипини ўзи ўчирса, файл қоларди.
//
// Эга тасдиқлади (2026-10-02): «ўчирилган клипни тиклаш» керак эмас,
// шунинг учун ўчириш тўлиқ бўлади.
//
// `deleteTvClipMedia` — ягона жой: иккала ўчириш йўли ҳам (эга ўчирди /
// муддати тугади) ўшандан ўтади, шунда улар ҳеч қачон бир-биридан
// фарқ қилиб кетмайди.
/** `tv_clips/{id}` ости-коллекциялари (firestore.rules: comments, likes, views). */
const TV_CLIP_SUBCOLLECTIONS = Object.freeze(['comments', 'likes', 'views']);
exports.onTvClipDeleted = functions
    // 300 с (аввал стандарт 60 с): оммабоп клипнинг минглаб `views`/`likes` ҳужжати ҳам ўчиб улгурсин (S6).
    .runWith(fnCaps.trigger({secrets: TV_CLIP_DELETE_SECRETS, timeoutSeconds: 300}))
    .firestore
    .document('tv_clips/{clipId}')
    .onDelete(async (snap) => {
      const clipId = snap.id;
      const clip = snap.data() || {};
      try {
        await deleteTvClipMedia(clipId, clip);
      } catch (e) {
        console.error('onTvClipDeleted cleanup:', clipId, e.message || e);
      }
      // Ости-коллекциялар (S6, аудит 2026-12-07): клип ҳужжати ўчганда `comments` (муаллиф телефони ва
      // матни), `likes`, `views` (кўрувчи телефонлари) ЎЧМАСДИ — эгасиз қолиб, шахсий маълумот сақланарди.
      // Ҳисоб ўчиришдаги каби `recursiveDelete` (account_deletion_content.js); ота ҳужжатга тегилмайди.
      for (const sub of TV_CLIP_SUBCOLLECTIONS) {
        try {
          await db.recursiveDelete(snap.ref.collection(sub));
        } catch (e) {
          console.error('onTvClipDeleted subcollection:', clipId, sub, e.message || e);
        }
      }
      // Дўкон маҳсулотидан клип id'сини олиб ташлаш — ҳар қандай ўчириш
      // йўли учун (аввал фақат эгасининг `deleteOwnClip`и қиларди; админ
      // ўчирганда `clipIds`да ўлик id қолиб, витрина «видео бор» дерди).
      // `arrayRemove` идемпотент — эгаси аллақачон олиб ташлаган бўлса ҳам
      // зарарсиз.
      // Маҳсулот видеоси (эга 2026-12-07): шу клип маҳсулотдаги `video` белгиси бўлса — олиб ташланади.
      if (isProductVideoClip(clip)) await productVideoSvc.clearForClip(clipId, clip);
      const shopItemId = String(clip.shopItemId || '').trim();
      if (shopItemId) {
        try {
          await db.collection('tv_shop_items').doc(shopItemId).update({
            clipIds: admin.firestore.FieldValue.arrayRemove(clipId),
          });
        } catch (e) {
          if (e.code !== 5) { // 5 = NOT_FOUND (маҳсулот ўчирилган)
            console.error('onTvClipDeleted shop item:', clipId, e.message || e);
          }
        }
      }
      // Ўчирилган клипнинг кўришлари профиль жамисидан ТУШИБ
      // КЕТМАСЛИГИ учун алоҳида жамғармага қўшилади.
      //
      // Нима учун керак: `totalViewCount` энди кунда бир марта тирик
      // клипларнинг `viewCount` йиғиндисидан ҳисобланади
      // (`reconcileTvProfileViews`). Усиз эга клипини ўчирса, профиль
      // жамиси ортга сакрарди. Ўчириш камдан-кам бўлгани учун бу
      // қўшимча ёзув сезиларли эмас.
      // K1 (эга 2026-12-07): ҳали йиғилмаган кўришлар `tv_clip_stats/{clipId}`да — улар ҳам
      // жамғармага қўшилади, stats ҳужжати эса клип билан бирга кетади.
      const statsRef = db.collection('tv_clip_stats').doc(clipId);
      let pending = {};
      try {
        const s = await statsRef.get();
        pending = s.exists ? (s.data() || {}) : {};
      } catch (e) {
        console.error('onTvClipDeleted stats read:', clipId, e.message || e);
      }
      try {
        const ownerId = canonicalUid(clip.ownerPhone);
        const views = require('./tv_clip_stats').mergeTvClipCounts(clip, pending).viewCount;
        if (ownerId && views > 0) {
          await db.collection('tv_public_profiles').doc(ownerId).set({
            deletedViewCount: admin.firestore.FieldValue.increment(views),
          }, {merge: true});
        }
      } catch (e) {
        console.error('onTvClipDeleted deletedViewCount:', clipId,
            e.message || e);
      }
      try {
        await statsRef.delete();
      } catch (e) {
        console.error('onTvClipDeleted stats delete:', clipId, e.message || e);
      }
    });

// ═════════════════════════════════════════════════════════════════════
// T1 SPIKE — HLS feasibility (video_engine ADR, video-core audit 2026-09).
//   Maqsad: `video_player` (Flutter) HLS multi-bitrate manifestni real
//   qurilmada o'ynata oladimi, ExoPlayer ichida ABR (bitrate switch)
//   o'zi ishlaydimi — shuni ARZON, IZOLYATSIYALANGAN dalilga aylantirish.
//   PROD PIPELINE'GA TEGMAYDI: `onTvClipCreated`/`transcodeTvClipVideo`,
//   `videoVariants`, `tv_clip_variants/` — hech biriga yozmaydi/o'qimaydi.
//   Faqat qo'lda (`hlsSpikeTranscode` callable) chaqiriladi, hech qanday
//   Firestore/Storage trigger yo'q. Natija butunlay alohida prefiksda:
//   `hls_spike/{clipId}/` — spike tugagach `deleteHlsSpike` bilan yoki
//   `hls_spike/` papkasini qo'lda o'chirib butunlay tozalanadi.
// ═════════════════════════════════════════════════════════════════════
const HLS_SPIKE_BUCKET = 'master-taxi-gurlan.firebasestorage.app';

const HLS_SPIKE_RENDITIONS = [
  {name: 'v0', height: 720, videoBitrate: '2000k', maxrate: '2140k', bufsize: '3000k'},
  {name: 'v1', height: 480, videoBitrate: '800k', maxrate: '856k', bufsize: '1200k'},
];

async function hlsSpikeRequireCaller(context) {
  if (!context || !context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Login kerak');
  }
  const uid = context.auth.uid;
  const doc = await db.collection('users').doc(uid).get();
  const role = (doc.data() || {}).role || 'user';
  if (!['admin', 'superadmin'].includes(role)) {
    throw new functions.https.HttpsError(
        'permission-denied', 'Faqat admin — bu vaqtinchalik spike funksiya');
  }
}

function hlsSpikeStoragePathFromUrl(url) {
  const match = /\/o\/([^?]+)/.exec(url || '');
  return match ? decodeURIComponent(match[1]) : null;
}

async function hlsSpikeUploadWithToken(bucket, localPath, destPath, contentType) {
  const token = crypto.randomUUID();
  await bucket.upload(localPath, {
    destination: destPath,
    metadata: {
      contentType,
      metadata: {firebaseStorageDownloadTokens: token},
    },
  });
  const encoded = encodeURIComponent(destPath);
  return `https://firebasestorage.googleapis.com/v0/b/${HLS_SPIKE_BUCKET}` +
      `/o/${encoded}?alt=media&token=${token}`;
}

exports.hlsSpikeTranscode = functions
    .runWith({timeoutSeconds: 540, memory: '2GB'})
    .https.onCall(async (data, context) => {
      await hlsSpikeRequireCaller(context);

      const clipId = String((data && data.clipId) || '').trim();
      const videoUrl = String((data && data.videoUrl) || '').trim();
      if (!clipId || !videoUrl) {
        throw new functions.https.HttpsError(
            'invalid-argument', 'clipId va videoUrl kerak');
      }
      const srcPath = hlsSpikeStoragePathFromUrl(videoUrl);
      if (!srcPath) {
        throw new functions.https.HttpsError(
            'invalid-argument', 'videoUrl Firebase Storage download URL emas');
      }

      const os = require('os');
      const path = require('path');
      const fs = require('fs');
      const {spawnSync} = require('child_process');
      const ffmpegPath = require('ffmpeg-static');

      const bucket = admin.storage().bucket(HLS_SPIKE_BUCKET);
      const workDir = fs.mkdtempSync(path.join(os.tmpdir(), `hls_${clipId}_`));
      const tmpIn = path.join(workDir, 'in.mp4');

      try {
        await bucket.file(srcPath).download({destination: tmpIn});

        try {
          fs.chmodSync(ffmpegPath, 0o755);
        } catch (_) {}

        for (const r of HLS_SPIKE_RENDITIONS) {
          fs.mkdirSync(path.join(workDir, r.name), {recursive: true});
        }

        const splitLabels = HLS_SPIKE_RENDITIONS.map((_, i) => `[vsplit${i}]`).join('');
        const scaleFilters = HLS_SPIKE_RENDITIONS
            .map((r, i) => `[vsplit${i}]scale=-2:${r.height}[v${i}out]`)
            .join('; ');
        const filterComplex =
            `[0:v]split=${HLS_SPIKE_RENDITIONS.length}${splitLabels}; ${scaleFilters}`;
        const varStreamMap = HLS_SPIKE_RENDITIONS
            .map((r, i) => `v:${i},a:${i},name:${r.name}`)
            .join(' ');

        const args = ['-i', tmpIn, '-filter_complex', filterComplex];
        HLS_SPIKE_RENDITIONS.forEach((r, i) => {
          args.push(
              '-map', `[v${i}out]`,
              `-c:v:${i}`, 'libx264', '-preset', 'veryfast',
              `-b:v:${i}`, r.videoBitrate,
              `-maxrate:v:${i}`, r.maxrate,
              `-bufsize:v:${i}`, r.bufsize,
              '-map', '0:a', `-c:a:${i}`, 'aac', `-b:a:${i}`, '128k',
          );
        });
        args.push(
            '-f', 'hls',
            '-hls_time', '6',
            '-hls_playlist_type', 'vod',
            '-hls_flags', 'independent_segments',
            '-hls_segment_filename', '%v/seg_%03d.ts',
            '-master_pl_name', 'master.m3u8',
            '-var_stream_map', varStreamMap,
            '-y', '%v/prog.m3u8',
        );

        const res = spawnSync(ffmpegPath, args, {
          stdio: 'inherit',
          maxBuffer: 128 * 1024 * 1024,
          cwd: workDir,
        });
        if (res.status !== 0) {
          throw new functions.https.HttpsError(
              'internal', `ffmpeg hls failed: ${res.status}`);
        }

        const destPrefix = `hls_spike/${clipId}`;
        const variantUrls = {};
        for (const r of HLS_SPIKE_RENDITIONS) {
          const localDir = path.join(workDir, r.name);
          const segFiles = fs.readdirSync(localDir).filter((f) => f.endsWith('.ts'));
          const segUrlByName = {};
          for (const segFile of segFiles) {
            const url = await hlsSpikeUploadWithToken(
                bucket, path.join(localDir, segFile),
                `${destPrefix}/${r.name}/${segFile}`, 'video/mp2t');
            segUrlByName[segFile] = url;
          }

          let playlistText = fs.readFileSync(
              path.join(localDir, 'prog.m3u8'), 'utf8');
          for (const [segFile, url] of Object.entries(segUrlByName)) {
            playlistText = playlistText.split(segFile).join(url);
          }
          const rewrittenLocal = path.join(localDir, 'prog_rewritten.m3u8');
          fs.writeFileSync(rewrittenLocal, playlistText, 'utf8');

          variantUrls[r.name] = await hlsSpikeUploadWithToken(
              bucket, rewrittenLocal, `${destPrefix}/${r.name}/prog.m3u8`,
              'application/vnd.apple.mpegurl');
        }

        let masterText = fs.readFileSync(
            path.join(workDir, 'master.m3u8'), 'utf8');
        for (const r of HLS_SPIKE_RENDITIONS) {
          masterText = masterText.split(`${r.name}/prog.m3u8`).join(variantUrls[r.name]);
        }
        const masterRewritten = path.join(workDir, 'master_rewritten.m3u8');
        fs.writeFileSync(masterRewritten, masterText, 'utf8');

        const masterUrl = await hlsSpikeUploadWithToken(
            bucket, masterRewritten, `${destPrefix}/master.m3u8`,
            'application/vnd.apple.mpegurl');

        return {ok: true, clipId, masterUrl, variantUrls};
      } catch (e) {
        console.error('hlsSpikeTranscode error:', clipId, e.message || e);
        if (e instanceof functions.https.HttpsError) throw e;
        throw new functions.https.HttpsError('internal', e.message || 'hls spike failed');
      } finally {
        try {
          fs.rmSync(workDir, {recursive: true, force: true});
        } catch (_) {}
      }
    });

/** T1 spike tozalash — sinov tugagach `hls_spike/{clipId}/` ni butunlay o'chiradi. */
exports.deleteHlsSpike = functions.https.onCall(async (data, context) => {
  await hlsSpikeRequireCaller(context);
  const clipId = String((data && data.clipId) || '').trim();
  if (!clipId) {
    throw new functions.https.HttpsError('invalid-argument', 'clipId kerak');
  }
  const bucket = admin.storage().bucket(HLS_SPIKE_BUCKET);
  await bucket.deleteFiles({prefix: `hls_spike/${clipId}/`});
  return {ok: true};
});

// ─────────────────────────────────────────────────────────────────────
// Клипнинг БАРЧА файлларини ўчиради — асл юклама, постер, тайёр
// вариантлар, HLS ва (R2 ҳолатида) edge кэш.
//
// Иккита чақирувчи бор ва иккиси ҳам шу ягона йўлдан ўтади:
//   `onTvClipDeleted`  — ҳужжат ўчирилганда (эга ўчирди, админ ўчирди)
//   `expireTvContent`  — «Кун янгиликлари» 24 соатда тугаганда
//                        (эга 2026-11-19; аввал 48, фаоллашувдан ҳисоб)
//
// Реклама (`category == 'ad'`) муддати тугаганда файллари АТАЙИН
// сақланади (кейинчалик қайта фаоллаштириш эҳтимоли) — бу қарор
// `expireTvContent` ичида, шу функцияни чақирмаслик орқали амалга
// ошади. Ҳужжатнинг ўзи ўчирилса эса реклама ҳам тўлиқ кетади.
//
// Профиль/like статистикаси `tv_public_profiles` да алоҳида туради ва
// бу ердан йўқолмайди.
// ─────────────────────────────────────────────────────────────────────
async function deleteTvClipMedia(clipId, data) {
  try {
    const bucket = admin.storage().bucket(
        'master-taxi-gurlan.firebasestorage.app');
    // Асл юклама ва постер ДОИМ Firebase Storage'да — юклаш йўли
    // ўзгармаган (қаранг: [buildTvClipOutput] устидаги изоҳ).
    // Фақат эганинг папкасидаги файллар (аудит HIGH-1: аввал URL'даги ҲАР ҚАНДАЙ йўл
    // ўчириларди — бегона файлни ўчириш мумкин эди).
    // Телефонсиз `tv_clips_u/<uid>/` папкаси ҳам (эга 2026-12-15) — эгалик Auth uid бўйича.
    const paths = (await Promise.all([
      tvClipOwnedStoragePathAsync(data.videoUrl, data.ownerPhone, tvOwnerAuthUid),
      tvClipOwnedStoragePathAsync(data.posterUrl, data.ownerPhone, tvOwnerAuthUid),
    ])).filter(Boolean);
    await Promise.all(paths.map((p) =>
      bucket.file(p).delete().catch(() => {})));
    // Тайёр вариантлар эса Firebase'да ҳам, R2'да ҳам бўлиши мумкин —
    // иккаласи текширилади ва R2 ҳолатида edge кэш ҳам тозаланади.
    await purgeTvClipOutputs(clipId, data);
  } catch (e) {
    console.error('deleteTvClipMedia:', clipId, e.message || e);
  }
}

// ─────────────────────────────────────────────────────────────────────
// AVAGram лентаси — олдиндан тайёрланган JSON (Phase 3, сервер ярми).
//
// Ҳозир лента ҳар очилганда Firestore'дан ўқилади ва сўров қайтарган
// ҲАР ҲУЖЖАТ учун битта read кетади (саҳифада 20 та). Мазмун эса барча
// томошабин учун бир хил. Шунинг учун уни даврий равишда тайёрлаб,
// R2'га қўйиш мантиқлироқ: лента учун Firestore read → 0, кечикиш
// ~200 мс дан ~50 мс га тушади.
//
// Соф қарорлар (ҳовуз, майдонлар, саҳифалаш, ўзгариш имзоси) `tv_feed.js`
// да (`test/tv_feed.test.js`), I/O — `tv_feed_build.js`
// (`test/tv_feed_build_cf.test.js`). Клиент: `tv_feed_cdn.dart` (6 соатдан
// эски саҳифани ташлайди → Firestore'га қайтади).
//
// 1-тўлқин (эга 2026-12-14): аввал ҳар юришда барча фаол клиплар (~230)
// ўқилиб, 33 саҳифа қайта ёзиларди (кунига ≈66.5k read). Энди арзон имзо
// (белги + мета + `tv_clip_stats`) ўзгармаган бўлса юриш чиқади; қайта
// қурилса фақат ўзгарган саҳифалар ёзилади.
// A2-03 (эга 2026-12-19): `tv_clip_stats` skip юришида ўқилмайди (2 read) — фақат 60 дақ ўтгач ёки қайта қуришда.
// Эга 2026-12-19 («кўчир, бу мени талабим»): тўлиқ қуриш кунига бир марта (Тошкент 04:00; аввал ҳар соат);
// орада ҳар 4 соатда штамп — саҳифалар R2'дан ўқилиб фақат `builtAtMs` янгиланади (Firestore'сиз).
const TV_FEED_SECRETS = ['R2_ACCESS_KEY_ID', 'R2_SECRET_ACCESS_KEY'];

exports.buildTvFeedJson = fnCaps.schedule(functions
  .runWith(fnCaps.scheduler({
    timeoutSeconds: 300,
    memory: '512MB',
    secrets: TV_FEED_SECRETS,
  }))
  .pubsub, 'every 5 minutes')
  .onRun(async () => {
    const bucketName = 'master-taxi-gurlan.firebasestorage.app';

    let out;
    try {
      out = buildTvClipOutput(true, admin.storage().bucket(bucketName),
          bucketName);
    } catch (e) {
      console.error('buildTvFeedJson: R2 mijozi yo\'q —', e.message || e);
      return null;
    }

    // K1 (эга 2026-12-07): кўриш/лайк/изоҳ `tv_clip_stats`да — лентадаги сон = клип + ҳали
    // йиғилмаган дельта (`tv_feed_build.js` ичида, аввалгидек).
    await require('./tv_feed_build').runTvFeedBuild({db, admin, out});
    return null;
  });

// ─────────────────────────────────────────────────────────────────────
// `tv_public_profiles.totalViewCount` — кунда бир марта қайта ҳисоблаш.
//
// НИМА УЧУН СЕРВЕРДА. Илгари бу счётчик ҲАР КЎРИШДА, клиент
// транзакциясида ошириларди — яъни энг кўп такрорланадиган ёзувга
// учинчи ёзув ва иккинчи ўқиш қўшиларди. Счётчик эса фақат канал
// сарлавҳасида кўрсатилади, реал вақтда аниқ бўлиши шарт эмас.
// Ўлчов: `docs/video-architecture/cost_model.py`, E варианти —
// 10k DAU'да кўриш ёзуви 3 тадан 2 тага тушади.
//
// ФОРМУЛА: тирик клипларнинг `viewCount` йиғиндиси + ўчирилганлари
// (`deletedViewCount`, `onTvClipDeleted` тўплайди). Шунда эга клипини
// ўчирса ҳам жами ортга сакрамайди. K1 (2026-12-07): аввал `tv_clip_stats`
// дельталари клипларга йиғилади (улгурмаганлари жамига алоҳида қўшилади).
//
// ЎТИШ ДАВРИ: эски илова версиялари ҳамон `totalViewCount`ни ўзи
// оширади (`firestore.rules` бунга ҳали рухсат беради). Зарари йўқ —
// кейинги тунги юриш қийматни тўғрисига қайтаради.
exports.reconcileTvProfileViews = functions
  .runWith(fnCaps.scheduler({timeoutSeconds: 540, memory: '512MB'}))
  .pubsub
  .schedule('every day 03:30')
  .timeZone('Asia/Tashkent')
  .onRun(async () => {
    const PAGE = 1000;
    const live = new Map();
    let cursor = null;
    let clips = 0;

    // K1 (эга 2026-12-07): аввал `tv_clip_stats` дельталари клип ҳужжатларига йиғилади
    // (`tv_clip_stats.js`). Вақт чегараси — функциянинг 540 с'идан ҳисоб учун жой қолсин;
    // улгурмаганлари пастда жамига алоҳида қўшилади ва эртага йиғилади.
    const tvClipStats = require('./tv_clip_stats');
    const fold = await tvClipStats.foldTvClipStats(db, admin, {deadlineMs: Date.now() + 240000});
    const ownerByClip = fold.done ? null : new Map();

    for (;;) {
      let q = db.collection('tv_clips')
          .orderBy(admin.firestore.FieldPath.documentId())
          .limit(PAGE);
      if (cursor) q = q.startAfter(cursor);
      const snap = await q.get();
      if (snap.empty) break;
      for (const doc of snap.docs) {
        const d = doc.data() || {};
        const owner = canonicalUid(d.ownerPhone);
        if (!owner) continue;
        if (ownerByClip) ownerByClip.set(doc.id, owner);
        const v = Math.trunc(Number(d.viewCount) || 0);
        if (v > 0) live.set(owner, (live.get(owner) || 0) + v);
      }
      clips += snap.size;
      cursor = snap.docs[snap.docs.length - 1];
      if (snap.size < PAGE) break;
    }
    if (ownerByClip) {
      for (const [clipId, s] of await tvClipStats.readTvClipStatsMap(db)) {
        const owner = ownerByClip.get(clipId);
        const v = Math.max(0, Math.trunc(Number(s.viewCount) || 0));
        if (owner && v > 0) live.set(owner, (live.get(owner) || 0) + v);
      }
    }

    const profiles = await db.collection('tv_public_profiles').get();
    let batch = db.batch();
    let pending = 0;
    let changed = 0;

    let seeded = 0;
    for (const doc of profiles.docs) {
      const d = doc.data() || {};
      const liveSum = live.get(doc.id) || 0;
      const have = Math.trunc(Number(d.totalViewCount) || 0);

      // БИРИНЧИ ЮРИШ — тарихни йўқотмаслик учун уруғлантириш.
      //
      // Бугунги `totalViewCount` клиентлар томонидан ошириб борилган ва
      // унда АЛЛАҚАЧОН ўчирилган/муддати тугаган клипларнинг кўришлари
      // ҳам бор. Янги формула эса тирик клиплардан ҳисоблайди, яъни
      // `deletedViewCount` сиз биринчи юришдаёқ жами ТУШИБ КЕТАРДИ.
      //
      // Шунинг учун майдон ҳали йўқ бўлса, у эски жамининг тирик
      // йиғиндидан ортиғи сифатида бир марта уруғлантирилади. Кейин
      // уни `onTvClipDeleted` одатдагидек тўплайверади.
      const patch = {};
      let deleted;
      if (d.deletedViewCount === undefined || d.deletedViewCount === null) {
        deleted = Math.max(0, have - liveSum);
        patch.deletedViewCount = deleted;
        seeded++;
      } else {
        deleted = Math.trunc(Number(d.deletedViewCount) || 0);
      }

      const want = liveSum + deleted;
      if (want !== have) patch.totalViewCount = want;
      if (Object.keys(patch).length === 0) continue;

      batch.update(doc.ref, patch);
      changed++;
      if (++pending >= 400) {
        await batch.commit();
        batch = db.batch();
        pending = 0;
      }
    }
    if (pending > 0) await batch.commit();

    console.log(
        `reconcileTvProfileViews: ${clips} klip, ${profiles.size} profil, ` +
        `${changed} ta yangilandi, ${seeded} ta deletedViewCount urug'landi`);
    console.log(JSON.stringify({
      action: 'tv_clip_stats_fold', result: fold.done ? 'done' : 'partial',
      folded: fold.folded, noop: fold.noop, orphan: fold.orphan, failed: fold.failed,
    }));
    return null;
  });

exports.expireTvContent = fnCaps.schedule(functions
  .runWith(fnCaps.scheduler({secrets: TV_CLIP_DELETE_SECRETS}))
  .pubsub, 'every 15 minutes')
  .onRun(async () => {
    // Эга қарори 2026-11-19: «Кун янгиликлари» 24 соат (аввал 48) ва
    // ФАОЛЛАШУВДАН (`activatedAt`, модерация/авто-тасдиқ) ҳисобланади.
    // `activatedAt >= createdAt` бўлгани учун `createdAt < cutoff` сўрови
    // тугаганларнинг ҳаммасини қамрайди (мавжуд индекс, янгиси керак
    // эмас); модерацияда узоқ турган, яқинда тасдиқланган янгилик эса
    // хотирада `isNewsExpired` билан қолдирилади. Эски ҳужжат
    // (`activatedAt` йўқ) — `createdAt` бўйича.
    const {isNewsExpired, TV_NEWS_WINDOW_MS} = require('./tv_news_window');
    const now = admin.firestore.Timestamp.now();
    const newsCutoff = admin.firestore.Timestamp.fromMillis(
      now.toMillis() - TV_NEWS_WINDOW_MS,
    );

    const [newsCandidatesSnap, expiredAdsSnap] = await Promise.all([
      db.collection('tv_clips')
        .where('category', '==', 'news')
        .where('status', '==', 'active')
        .where('createdAt', '<', newsCutoff)
        .limit(200)
        .get(),
      db.collection('tv_clips')
        .where('category', '==', 'ad')
        .where('status', '==', 'active')
        .where('expiresAt', '<', now)
        .limit(200)
        .get(),
    ]);
    const nowMs = now.toMillis();
    const expiredNewsDocs = newsCandidatesSnap.docs.filter((doc) =>
      isNewsExpired(doc.data() || {}, nowMs));

    let batch = db.batch();
    let writes = 0;
    async function flush() {
      if (writes === 0) return;
      await batch.commit();
      batch = db.batch();
      writes = 0;
    }

    for (const doc of expiredNewsDocs) {
      batch.update(doc.ref, {
        status: 'expired',
        expiredAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      writes++;
      if (writes >= 400) await flush();
    }
    for (const doc of expiredAdsSnap.docs) {
      batch.update(doc.ref, {
        status: 'expired',
        expiredAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      writes++;
      if (writes >= 400) await flush();
    }
    await flush();

    await Promise.all(expiredNewsDocs.map((doc) =>
      deleteTvClipMedia(doc.id, doc.data() || {})));

    console.log(
      `expireTvContent: news=${expiredNewsDocs.length}` +
      ` (nomzod=${newsCandidatesSnap.size}) ads=${expiredAdsSnap.size}`,
    );
  });

// ─────────────────────────────────────────────────────────────────────
// TV Market — «Реклама ва Эълонлар»: 5 тариф (basic/visibility/home/
// premium/pro_max) × 3 муддат (7/15/30 кун) — AVA TV admin tarif jadvali.
// Нарх `settings/app.tvAdPricing.{tier}.{durationDays}` (admin panel:
// `tv_ad_pricing_admin_screen.dart`, `settings/{docId}` rule — isAdmin()
// client to'g'ridan-to'g'ri yozadi, CF shart emas); topilmasa
// TV_AD_TIER_PRICING_DEFAULT — jadvaldagi boshlang'ich narxlar.
// bonusBalance CF orqaligina yoziladi (walletFieldsUntouched rule) —
// shuning uchun 'ad' klip alohida callable orqali, wallet debit bilan
// bitta tranzaksiyada yaratiladi (klient to'g'ridan-to'g'ri yoza olmaydi).
// ─────────────────────────────────────────────────────────────────────
const TV_AD_TIERS = ['basic', 'visibility', 'home', 'premium', 'pro_max'];
const TV_AD_DURATIONS = [7, 15, 30];
const TV_AD_TIER_PRICING_DEFAULT = {
  basic: {7: 20000, 15: 30000, 30: 50000},
  visibility: {7: 30000, 15: 50000, 30: 75000},
  home: {7: 50000, 15: 75000, 30: 100000},
  premium: {7: 75000, 15: 100000, 30: 175000},
  pro_max: {7: 100000, 15: 150000, 30: 250000},
};

// Ҳудуд қамрови — туман (аввалги ягона хатти-ҳаракат) / вилоят / республика.
// Нарх = тариф×муддат базаси × шу қамров кўпайтма (admin
// `settings/app.tvAdScopeMultiplier` орқали таҳрирлайди).
const TV_AD_SCOPES = ['district', 'region', 'national'];
const TV_AD_SCOPE_MULTIPLIER_DEFAULT = {district: 1, region: 2, national: 4};

async function tvAdPriceFor(tier, durationDays, scope) {
  let base = 0;
  let multiplier = TV_AD_SCOPE_MULTIPLIER_DEFAULT[scope] || 1;
  try {
    const snap = await db.collection('settings').doc('app').get();
    const d = snap.data() || {};
    const map = d.tvAdPricing;
    const tierMap = map && typeof map === 'object' ? map[tier] : null;
    base = tierMap && typeof tierMap === 'object' &&
        tierMap[String(durationDays)] != null
      ? Number(tierMap[String(durationDays)]) || 0
      : (TV_AD_TIER_PRICING_DEFAULT[tier] || {})[durationDays] || 0;
    const scaleMap = d.tvAdScopeMultiplier;
    if (scaleMap && typeof scaleMap === 'object' && scaleMap[scope] != null) {
      multiplier = Number(scaleMap[scope]) || multiplier;
    }
  } catch (_) {
    base = (TV_AD_TIER_PRICING_DEFAULT[tier] || {})[durationDays] || 0;
  }
  return Math.round(base * multiplier);
}

exports.publishTvAd = functions.https.onCall(async (data, context) => {
  try {
    if (!context.auth) {
      throw new functions.https.HttpsError(
          'unauthenticated', 'Authentication required');
    }

    const idempotencyKey = String(data.idempotencyKey || '').trim();
    if (!idempotencyKey) {
      throw new functions.https.HttpsError(
          'invalid-argument', 'idempotencyKey required');
    }
    const idemRef = db.collection('wallet_idempotency')
        .doc('tv_ad_' + idempotencyKey);
    const existingIdem = await idemRef.get();
    if (existingIdem.exists) {
      return existingIdem.data().result || {ok: true, duplicate: true};
    }

    const durationDays = parseInt(String(data.durationDays || 0), 10);
    if (!TV_AD_DURATIONS.includes(durationDays)) {
      throw new functions.https.HttpsError(
          'invalid-argument', 'durationDays must be 7, 15 or 30');
    }
    const tier = String(data.tier || '').trim();
    if (!TV_AD_TIERS.includes(tier)) {
      throw new functions.https.HttpsError(
          'invalid-argument', `tier must be one of ${TV_AD_TIERS.join(', ')}`);
    }
    const scope = String(data.scope || 'district').trim();
    if (!TV_AD_SCOPES.includes(scope)) {
      throw new functions.https.HttpsError(
          'invalid-argument', `scope must be one of ${TV_AD_SCOPES.join(', ')}`);
    }

    const videoUrl = String(data.videoUrl || '').trim();
    const title = String(data.title || '').trim();
    if (!videoUrl || !title) {
      throw new functions.https.HttpsError(
          'invalid-argument', 'videoUrl and title required');
    }
    const posterUrl = String(data.posterUrl || '').trim();
    const description = String(data.description || '').trim();
    const price = parseInt(String(data.price || 0), 10) || 0;
    const districtId = String(data.districtId || '').trim();
    const districtLabel = String(data.districtLabel || '').trim();
    const regionId = String(data.regionId || '').trim();
    if (scope !== 'district' && !regionId) {
      throw new functions.https.HttpsError(
          'invalid-argument', 'regionId required for region/national scope');
    }
    const ownerName = String(data.ownerName || '').trim();
    const showPhone = data.showPhone !== false;
    const searchTokens = Array.isArray(data.searchTokens)
      ? data.searchTokens.map((t) => String(t)).filter(Boolean)
      : [];
    // Тўловдан олдин кўрсатилган «реклама AVA тармоқларига ҳам чиқади»
    // огоҳлантириши версияси (7-босқич). Эски илова юбормайди — ёзилмайди.
    const socialNoticeVersion = Number.isInteger(data.socialNoticeVersion) &&
        data.socialNoticeVersion > 0 && data.socialNoticeVersion < 100 ?
      data.socialNoticeVersion : 0;

    const uid = canonicalUid(callerPhone(context));
    if (!uid || uid.length < 9) {
      throw new functions.https.HttpsError(
          'permission-denied', 'Phone mismatch');
    }

    // Ихтиёрий: реклама ЭГАСИНИНГ ўз фаол каталог маҳсулотига боғланади (Бизнес харитаси «Реклама қилиш», эга қарори
    // 2026-10-24): клипда `shopItemId` бўлади — томошабин дўконда шу маҳсулотга ўтади. Мижозга ишонилмайди (18-банд):
    // ҳужжат мавжуд, фаол ва эгаси шу чақирувчи бўлиши шарт — ТЎЛОВДАН ОЛДИН текширилади (`SHOP_ITEM_INVALID`).
    const shopItemId = data.shopItemId == null ? '' : String(data.shopItemId).trim();
    if (shopItemId && !/^[A-Za-z0-9_-]{1,128}$/.test(shopItemId)) {
      throw new functions.https.HttpsError(
          'invalid-argument', 'SHOP_ITEM_INVALID', {code: 'SHOP_ITEM_INVALID'});
    }
    const shopItemRef = shopItemId ?
      db.collection('tv_shop_items').doc(shopItemId) : null;

    const adPrice = await tvAdPriceFor(tier, durationDays, scope);
    const userRef = db.collection('users').doc(uid);
    const clipRef = db.collection('tv_clips').doc();
    const expiresAt = admin.firestore.Timestamp.fromMillis(
      Date.now() + durationDays * 24 * 60 * 60 * 1000,
    );

    const result = await db.runTransaction(async (t) => {
      const idemSnap = await t.get(idemRef);
      if (idemSnap.exists) {
        return idemSnap.data().result || {ok: true, duplicate: true};
      }

      if (shopItemRef) {
        const itemSnap = await t.get(shopItemRef);
        const item = itemSnap.exists ? (itemSnap.data() || {}) : null;
        if (!item || item.status !== 'active' ||
            canonicalUid(String(item.ownerPhone || '')) !== uid) {
          throw new functions.https.HttpsError(
              'failed-precondition', 'SHOP_ITEM_INVALID',
              {code: 'SHOP_ITEM_INVALID'});
        }
      }

      if (adPrice > 0) {
        const userSnap = await t.get(userRef);
        if (!userSnap.exists) {
          throw new functions.https.HttpsError('not-found', 'user not found');
        }
        const balance = (userSnap.data() || {}).bonusBalance || 0;
        if (balance < adPrice) {
          throw new functions.https.HttpsError(
              'failed-precondition', 'insufficient_balance');
        }
        // Ledger кўзгуси (READ фазаси) — аввал `bonusBalance` ledger'сиз
        // камаярди, passenger_credit эса камаймасди (ҳамён аудити Y-1).
        const bonusCtx = await settlementLedger.prepareBonusInTx(
            t, db, userRef.id, { idempotencyKey: `tv_ad_${clipRef.id}` });
        if (bonusCtx.jExists) {
          throw new functions.https.HttpsError(
              'aborted', 'LEDGER_KEY_CONFLICT');
        }
        t.update(userRef, {
          bonusBalance: admin.firestore.FieldValue.increment(-adPrice),
          balanceUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
        });
        settlementLedger.commitBonusInTx(t, bonusCtx, {
          delta: -adPrice,
          kind: 'tv_ad_purchase',
          refType: 'tv_clip',
          refId: clipRef.id,
          meta: { tier, durationDays, scope },
          postedBy: uid,
          postedRole: 'client',
        });
        const ledgerRef = userRef.collection('wallet_ledger').doc();
        t.set(ledgerRef, {
          type: 'tv_ad_purchase',
          amount: adPrice,
          debitCredit: 'debit',
          note: `TV Market реклама (${tier}) — ${durationDays} кун`,
          refType: 'tv_clip',
          refId: clipRef.id,
          createdAt: admin.firestore.FieldValue.serverTimestamp(),
        });
      }

      // Реклама — тўлов қилинган заҳоти `active`: пул тўлангач модерация
      // кутиб турилса, рад этилганда пулни қайтариш муаммоси чиқади (🔴1).
      // Ижтимоий тармоққа чиқариш (IG+FB+Telegram, мажбурий) —
      // `onTvClipSocialPublish` триггери shu `active` yozuvidan keyin
      // avtomatik ishga tushadi (tv_social_publish.js `requestedNetworks`).
      t.set(clipRef, {
        videoUrl,
        posterUrl,
        title,
        price,
        districtId,
        districtLabel,
        ownerPhone: uid,
        ownerName,
        category: 'ad',
        description,
        likeCount: 0,
        commentCount: 0,
        viewCount: 0,
        status: 'active',
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
        expiresAt,
        adDurationDays: durationDays,
        adTier: tier,
        adScope: scope,
        ...(regionId ? {regionId} : {}),
        ...(shopItemId ? {shopItemId} : {}),
        showPhone,
        socialConsent: false,
        ...(socialNoticeVersion ? {socialNoticeVersion} : {}),
        processingStatus: 'ready',
        ...(searchTokens.length ? {searchTokens} : {}),
      });

      const res = {ok: true, clipId: clipRef.id, price: adPrice};
      t.set(idemRef, {
        type: 'publishTvAd',
        result: res,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      return res;
    });

    return result;
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('publishTvAd:', e);
    throw new functions.https.HttpsError(
        'internal', e.message || 'publishTvAd failed');
  }
});

// ─────────────────────────────────────────────────────────────────────
// TV Market — мавжуд эълонни узайтириш. Муддати тугаган (`expired`) ёки
// ҳали фаол эълонга янги муддат сотиб олинади: видеони қайта юклаш ва
// нолдан жойлаш шарт эмас. Нарх/тўлов `publishTvAd` билан бир хил
// (`settings/app.tvAdPricing` → tier × durationDays), wallet debit ва
// clip янгиланиши битта транзакцияда.
// ─────────────────────────────────────────────────────────────────────
exports.renewTvAd = functions.https.onCall(async (data, context) => {
  try {
    if (!context.auth) {
      throw new functions.https.HttpsError(
          'unauthenticated', 'Authentication required');
    }

    const idempotencyKey = String(data.idempotencyKey || '').trim();
    if (!idempotencyKey) {
      throw new functions.https.HttpsError(
          'invalid-argument', 'idempotencyKey required');
    }
    const idemRef = db.collection('wallet_idempotency')
        .doc('tv_ad_renew_' + idempotencyKey);
    const existingIdem = await idemRef.get();
    if (existingIdem.exists) {
      return existingIdem.data().result || {ok: true, duplicate: true};
    }

    const clipId = String(data.clipId || '').trim();
    if (!clipId) {
      throw new functions.https.HttpsError(
          'invalid-argument', 'clipId required');
    }
    const durationDays = parseInt(String(data.durationDays || 0), 10);
    if (!TV_AD_DURATIONS.includes(durationDays)) {
      throw new functions.https.HttpsError(
          'invalid-argument', 'durationDays must be 7, 15 or 30');
    }
    const tier = String(data.tier || '').trim();
    if (!TV_AD_TIERS.includes(tier)) {
      throw new functions.https.HttpsError(
          'invalid-argument', `tier must be one of ${TV_AD_TIERS.join(', ')}`);
    }

    const uid = canonicalUid(callerPhone(context));
    if (!uid || uid.length < 9) {
      throw new functions.https.HttpsError(
          'permission-denied', 'Phone mismatch');
    }

    const userRef = db.collection('users').doc(uid);
    const clipRef = db.collection('tv_clips').doc(clipId);
    // Ledger калити серверда (мижоз `idempotencyKey`и эмас — уни бошқа
    // CF орқали олдиндан банд қилиб, кўзгуни ўчириш мумкин эди).
    const ledgerOpId = db.collection('tv_clips').doc().id;

    const result = await db.runTransaction(async (t) => {
      const idemSnap = await t.get(idemRef);
      if (idemSnap.exists) {
        return idemSnap.data().result || {ok: true, duplicate: true};
      }

      const clipSnap = await t.get(clipRef);
      if (!clipSnap.exists) {
        throw new functions.https.HttpsError('not-found', 'clip not found');
      }
      const clip = clipSnap.data() || {};
      if (clip.category !== 'ad') {
        throw new functions.https.HttpsError(
            'failed-precondition', 'not_an_ad');
      }
      // Админ блоклаган рекламани узайтириб бўлмайди: аввал пул ечилиб,
      // `blocked` ўзгармасди — мижоз ҳеч нарса олмай тўларди.
      if (String(clip.status || '') === 'blocked') {
        throw new functions.https.HttpsError(
            'failed-precondition', 'TV_AD_BLOCKED');
      }
      if (canonicalUid(String(clip.ownerPhone || '')) !== uid) {
        throw new functions.https.HttpsError('permission-denied', 'not_owner');
      }
      // Қамров клиентдан эмас — мавжуд клипдан ўқилади (арзонроқ
      // 'district' юбориб нархни пасайтиришнинг олдини олади).
      const scope = TV_AD_SCOPES.includes(clip.adScope) ? clip.adScope : 'district';
      const adPrice = await tvAdPriceFor(tier, durationDays, scope);

      if (adPrice > 0) {
        const userSnap = await t.get(userRef);
        if (!userSnap.exists) {
          throw new functions.https.HttpsError('not-found', 'user not found');
        }
        const balance = (userSnap.data() || {}).bonusBalance || 0;
        if (balance < adPrice) {
          throw new functions.https.HttpsError(
              'failed-precondition', 'insufficient_balance');
        }
        // Ledger кўзгуси (ҳамён аудити Y-1).
        const bonusCtx = await settlementLedger.prepareBonusInTx(
            t, db, userRef.id, { idempotencyKey: `tv_ad_renew_${ledgerOpId}` });
        if (bonusCtx.jExists) {
          throw new functions.https.HttpsError(
              'aborted', 'LEDGER_KEY_CONFLICT');
        }
        t.update(userRef, {
          bonusBalance: admin.firestore.FieldValue.increment(-adPrice),
          balanceUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
        });
        settlementLedger.commitBonusInTx(t, bonusCtx, {
          delta: -adPrice,
          kind: 'tv_ad_renew',
          refType: 'tv_clip',
          refId: clipId,
          meta: { tier, durationDays, scope },
          postedBy: uid,
          postedRole: 'client',
        });
        const ledgerRef = userRef.collection('wallet_ledger').doc();
        t.set(ledgerRef, {
          type: 'tv_ad_renew',
          amount: adPrice,
          debitCredit: 'debit',
          note: `TV Market реклама узайтириш (${tier}) — ${durationDays} кун`,
          refType: 'tv_clip',
          refId: clipId,
          createdAt: admin.firestore.FieldValue.serverTimestamp(),
        });
      }

      // Ҳали тугамаган эълон устига қўшилади, тугаган бўлса — ҳозирдан.
      const now = Date.now();
      const currentEnd = clip.expiresAt && typeof clip.expiresAt.toMillis ===
        'function' ? clip.expiresAt.toMillis() : 0;
      const base = currentEnd > now ? currentEnd : now;
      const expiresAt = admin.firestore.Timestamp.fromMillis(
        base + durationDays * 24 * 60 * 60 * 1000,
      );

      t.update(clipRef, {
        expiresAt,
        adDurationDays: durationDays,
        adTier: tier,
        // Реклама модерациядан ўтмайди (🔴1/3) — муддати тугаб `expired`
        // бўлганини тўлов заҳоти қайта фаоллаштирамиз; `blocked` (админ
        // тўхтатган) ҳолат ўзгармайди.
        ...(clip.status === 'blocked' ? {} : {status: 'active'}),
        expiredAt: admin.firestore.FieldValue.delete(),
      });

      const res = {
        ok: true,
        clipId,
        price: adPrice,
        expiresAt: expiresAt.toMillis(),
      };
      t.set(idemRef, {
        type: 'renewTvAd',
        result: res,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      return res;
    });

    return result;
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('renewTvAd:', e);
    throw new functions.https.HttpsError(
        'internal', e.message || 'renewTvAd failed');
  }
});

// Шаҳарлараро рейс: жўнашга ≤ 10 дақиқа қолганда салон тўлмаган бўлса 2 соатга
// суриш (кунига ≤ 4 марта). Мантиқ — `intercity_auto_shift.js`. Эски версия
// ҳеч ким ёзмайдиган `intercity_drivers.departureTime` ни ўқирди (ишламасди).
exports.autoUpdateDepartureTime =
    fnCaps.schedule(functions.runWith(fnCaps.scheduler()).pubsub, 'every 1 minutes')
        .onRun(async () => {
          const stats = await runAutoShift({ db, admin });
          console.log('autoUpdateDepartureTime', JSON.stringify(stats));
          return null;
        });

// ─────────────────────────────────────────────────────────────────────
// Local taxi: "осилиб қолган" reserved трипларни тозалаш (захира).
// Ҳайдовчи "Қабул" босиб трипни банд қилади (status: reserved), илова
// 10 сонияли таймер юритади. Агар илова ёпилса/интернет узилса, трип
// "reserved" ҳолатида осилиб қолмаслиги учун — бу CF ҳар 1 дақиқада
// reservedAt'дан 60+ сония ўтган reserved трипларни "searching"'га
// қайтаради (бошқа ҳайдовчилар яна кўра олиши учун).
// ─────────────────────────────────────────────────────────────────────
exports.releaseStaleReservations = fnCaps.schedule(functions.runWith(fnCaps.scheduler()).pubsub, 'every 1 minutes')
  .timeZone('Asia/Tashkent')
  .onRun(async () => {
    const cutoff = admin.firestore.Timestamp.fromDate(
        new Date(Date.now() - 60 * 1000)); // 60 сония олдин
    const snap = await db.collection('trips')
        .where('status', '==', 'reserved')
        .where('reservedAt', '<=', cutoff)
        .limit(100)
        .get();
    if (snap.empty) return null;

    const batch = db.batch();
    let count = 0;
    snap.forEach((doc) => {
      batch.update(doc.ref, {
        status: 'searching',
        reservedBy: '',
        reservedByName: '',
        reservedAt: admin.firestore.FieldValue.delete(),
      });
      count++;
    });
    await batch.commit();
    console.log(`releaseStaleReservations: ${count} trip(s) released`);
    return null;
  });

// ─────────────────────────────────────────────────────────────────────
// Settlement Ledger — sverka (reconciliation).
// Faqat admin/superadmin/finance/auditor o'qiy oladi. Invariantlarni
// tekshiradi: Σdr==Σcr, buxgalteriya tengligi, passenger_credit proeksiyasi.
// To'liq dizayn: docs/settlement_ledger_v1_uz.md
// ─────────────────────────────────────────────────────────────────────
exports.reconcileLedger = functions.https.onCall(async (data, context) => {
  await requireCallerRoles(
      context,
      ['superadmin', 'finance', 'auditor'],
      'Finance/audit role required',
  );
  return settlementLedger.reconcile(db);
});

// Пул назорати — битта snapshot (KPI + навбат + бугунги оқим).
exports.getMoneyControlSnapshot = functions.https.onCall(async (data, context) => {
  await requireCallerRoles(
      context,
      ['superadmin', 'finance', 'auditor'],
      'Finance/audit role required',
  );
  return settlementLedger.moneyControlSnapshot(db);
});

// Курьер нақдини кассага қабул қилиш (инкассация).
// Dr admin_cash / Cr courier_cash:{phone}
exports.receiveCourierCash = functions.https.onCall(async (data, context) => {
  const { uid: callerUid, role: callerRole } = await requireCallerRole(
      context, ['superadmin', 'finance'], 'Finance role required');
  const courierPhone = canonicalUid(data && (data.courierPhone || data.courierUid));
  const amount = Math.trunc(Number((data && data.amount) || 0));
  const opId = String((data && data.opId) || '').trim();
  if (!courierPhone || courierPhone.length < 12) {
    throw new functions.https.HttpsError('invalid-argument', 'courierPhone noto\'g\'ri');
  }
  if (!Number.isInteger(amount) || amount <= 0) {
    throw new functions.https.HttpsError('invalid-argument', 'amount musbat butun bo\'lsin');
  }
  if (!opId || opId.length < 6) {
    throw new functions.https.HttpsError('invalid-argument', 'opId (idempotency key) kerak');
  }
  // Ega 2026-12-07: moliya xodimi O'Z kuryer naqd qarzini yopolmaydi (9/12 alias bilan).
  financeGuards.assertNotSelfOperation(context, courierPhone, {
    action: 'receiveCourierCash', extraCallerIds: [callerUid],
  });
  const cashAcc = settlementLedger.courierCashAccount(courierPhone);
  const res = await settlementLedger.postEntry(db, {
    idempotencyKey: `courierInkassa:${opId}`,
    kind: 'courier_inkassa',
    refType: 'courier_inkassa',
    refId: opId,
    postedBy: callerUid,
    postedRole: callerRole,
    legs: [
      { account: 'admin_cash', dr: amount },
      { account: cashAcc, cr: amount },
    ],
  }, {
    mirrorBonus: false,
    meta: { courierPhone, amount },
    assert: ({ accounts }) => {
      const ca = accounts.get(cashAcc);
      if (!ca || ca.prev < amount) {
        throw new functions.https.HttpsError(
            'failed-precondition',
            `Курьерда етарли нақд йўқ (бор: ${ca ? ca.prev : 0})`);
      }
    },
    // admin_audit — ledger posti bilan AYNI tranzaksiyada (ega 2026-12-07, 41-band).
    onCommit: (tx) => financeGuards.writeAuditInTx(tx, {
      action: 'courier_inkassa', actor: callerUid, actorRole: callerRole,
      target: courierPhone, amount, opId,
    }),
  });
  const balSnap = await db.collection(settlementLedger.COL_ACCOUNTS).doc(cashAcc).get();
  const remaining = balSnap.exists ? ((balSnap.data() || {}).balance || 0) : 0;
  return {
    ok: true,
    idempotent: !!res.idempotent,
    amount,
    courierPhone,
    courierCashRemaining: remaining,
  };
});

// ─────────────────────────────────────────────────────────────────────
// Settlement Ledger — Daily Closing (Qadam 6).
//   closePeriod — kunlik davr qulfi. `period_closings/{YYYY-MM-DD}` ga
//   davr (UTC kun) yozuvlari + global reconcile snapshotini yozadi va
//   `locked: true` qiladi. Idempotent: davr qulflangan bo'lsa qayta hisoblamaydi.
//   journal_entries — o'zgarmas, shuning uchun qulf faqat snapshot/audit uchun.
// To'liq dizayn: docs/settlement_ledger_v1_uz.md (13-bo'lim)
// ─────────────────────────────────────────────────────────────────────
exports.closePeriod = functions.https.onCall(async (data, context) => {
  const callerUid = await requireCallerRoles(
      context, ['superadmin', 'finance'], 'Finance role required');

  const periodId = String((data && data.periodId) || '').trim() ||
      new Date().toISOString().slice(0, 10);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(periodId)) {
    throw new functions.https.HttpsError(
        'invalid-argument', 'periodId YYYY-MM-DD bo\'lsin');
  }

  const ref = db.collection('period_closings').doc(periodId);
  const existing = await ref.get();
  if (existing.exists && (existing.data() || {}).locked) {
    return {
      ok: true, alreadyClosed: true, periodId,
      totals: (existing.data() || {}).totals || {},
    };
  }

  const from = new Date(`${periodId}T00:00:00.000Z`);
  const to = new Date(from.getTime() + 24 * 3600 * 1000);
  const fromTs = admin.firestore.Timestamp.fromDate(from);
  const toTs = admin.firestore.Timestamp.fromDate(to);

  // Global invariant snapshot (Σ=0, identity, proeksiya).
  const rec = await settlementLedger.reconcile(db);

  // Davr ichidagi yozuvlar (ts oralig'i [from, to)).
  const jSnap = await db.collection('journal_entries')
      .where('ts', '>=', fromTs)
      .where('ts', '<', toTs)
      .get();
  let periodDr = 0;
  let periodCr = 0;
  const kinds = {};
  jSnap.forEach((d) => {
    const x = d.data() || {};
    for (const l of (x.legs || [])) {
      periodDr += l.dr || 0;
      periodCr += l.cr || 0;
    }
    const k = x.kind || 'unknown';
    kinds[k] = (kinds[k] || 0) + 1;
  });

  const totals = {
    periodEntryCount: jSnap.size,
    periodDr,
    periodCr,
    periodBalanced: periodDr === periodCr,
    kinds,
    globalAssets: rec.assets,
    globalLiabilities: rec.liabilities,
    globalEntryCount: rec.entryCount,
    globalAccountCount: rec.accountCount,
    balanced: rec.balanced,
    identityOk: rec.identityOk,
    projectionOk: rec.projectionOk,
    mismatchCount: (rec.mismatches || []).length,
  };

  await ref.set({
    periodId,
    from: fromTs,
    to: toTs,
    closedBy: callerUid,
    closedAt: admin.firestore.FieldValue.serverTimestamp(),
    locked: true,
    totals,
  }, { merge: true });

  return { ok: true, periodId, locked: true, totals };
});

/**
 * Cash Exchange — bitta UI amali, orqada 2 journal:
 *   1) cash_in:        Dr admin_cash / Cr admin_clearing
 *   2) cash_to_wallet: Dr admin_clearing / Cr passenger_credit:{uid}
 * Net: admin_cash +, passenger_credit +, clearing 0. Manfiy wallet yo'q.
 */
//
// Moliya himoyasi (ega 2026-12-07, admin audit P1) — cashExchange / walletToCash:
//   - kim chaqira oladi O'ZGARMADI (finance/superadmin);
//   - o'z hamyoni bo'yicha amal taqiq (token telefoni, 9/12 alias) — FINANCE_SELF_OPERATION_FORBIDDEN;
//   - admin_audit (actor, actorRole, action, target, amount, opId, reason) — ledger posti bilan AYNI tx;
//   - postedRole — chaqiruvchining HAQIQIY roli (avval qattiq 'finance');
//   - ikkinchi tasdiq: settings/anomaly_settings.financeSecondApprovalThreshold (yo'q = avvalgidek);
//     amount > chegara → finance_approvals/{kind}_{opId} pending, adminDecideFinanceApproval bajaradi.
//   - idempotent (opId kalitlari o'zgarmadi) va tranzaksiyali.
// Batafsil: functions/finance_guards.js.

/**
 * Ikkinchi tasdiq turlari reyestri (ega 2026-12-07): kind → { journalKeys(opId), run(args) }.
 *   journalKeys — shu amalning jurnal kalitlari (idempotentlik / qisman bajarilganlik tekshiruvi);
 *   run — tasdiqlovchi nomidan bajaradi: precheck (assertApprovalClaimedInTx) + pul yozuvi + audit +
 *         markApprovedInTx BITTA tranzaksiyada.
 * Boshqa modullar (telegram_wallet_bot.js) registerFinanceApprovalKind orqali qo'shadi.
 */
const FINANCE_APPROVAL_JOURNAL_KEYS = {
  cashExchange: (opId) => [`cashExchange_in:${opId}`, `cashExchange_wallet:${opId}`],
  walletToCash: (opId) => [`walletToCash:${opId}`],
  creditSupplier: (opId) => [`bonus:${opId}`],
  confirmPayout: (opId) => [`bonus:${opId}`],
};

function registerFinanceApprovalKind(kind, { journalKeys, run }) {
  if (typeof run !== 'function' || typeof journalKeys !== 'function') {
    throw new Error(`registerFinanceApprovalKind(${kind}): run/journalKeys kerak`);
  }
  FINANCE_APPROVAL_JOURNAL_KEYS[kind] = journalKeys;
  // eslint-disable-next-line no-use-before-define
  FINANCE_APPROVAL_RUNNERS[kind] = run;
}

function financeApprovalAuditExtra(approval, approverNote) {
  if (!approval) return {};
  return {
    approvalId: approval.id,
    initiator: String(approval.initiator || ''),
    initiatorRole: String(approval.initiatorRole || ''),
    ...(approverNote ? { approverNote: String(approverNote).trim().slice(0, 300) } : {}),
  };
}

/**
 * Cash Exchange ledger posti (2 journal, kalitlar avvalgidek). Audit va (tasdiq yo'li bo'lsa) so'rov
 * holati — 2-postning (foydalanuvchi hamyoniga yozuvchi) tranzaksiyasida, atomar.
 */
async function postCashExchangeOp({
  actorUid, actorRole, userUid12, amount, opId, reason = '', approval = null, approverNote = '',
}) {
  const pcAcc = settlementLedger.passengerCreditAccount(userUid12);
  const precheck = approval
    ? (tx) => financeGuards.assertApprovalClaimedInTx(tx, approval.id, actorUid)
    : null;
  const metaExtra = approval ? { approvalId: approval.id } : {};
  const inRes = await settlementLedger.postEntry(db, {
    idempotencyKey: `cashExchange_in:${opId}`,
    kind: 'cash_in',
    refType: 'cash_exchange',
    refId: opId,
    postedBy: actorUid,
    postedRole: actorRole,
    legs: [
      { account: 'admin_cash', dr: amount },
      { account: 'admin_clearing', cr: amount },
    ],
  }, {
    mirrorBonus: false,
    meta: { userUid: userUid12, amount, step: 'cash_in', ...metaExtra },
    precheck,
  });

  const wRes = await settlementLedger.postEntry(db, {
    idempotencyKey: `cashExchange_wallet:${opId}`,
    kind: 'cash_to_wallet',
    refType: 'cash_exchange',
    refId: opId,
    postedBy: actorUid,
    postedRole: actorRole,
    legs: [
      { account: 'admin_clearing', dr: amount },
      { account: pcAcc, cr: amount },
    ],
  }, {
    mirrorBonus: true,
    walletLedgerType: 'cash_to_wallet',
    meta: { userUid: userUid12, amount, step: 'cash_to_wallet', ...metaExtra },
    precheck,
    onCommit: (tx) => {
      financeGuards.writeAuditInTx(tx, {
        action: 'cash_exchange', actor: actorUid, actorRole, target: userUid12, amount, opId, reason,
        extra: financeApprovalAuditExtra(approval, approverNote),
      });
      if (approval) financeGuards.markApprovedInTx(tx, approval.id, actorUid, actorRole);
    },
  });
  return { idempotent: !!(inRes.idempotent && wRes.idempotent) };
}

/** Wallet → Cash ledger posti: Dr passenger_credit / Cr admin_cash; manfiy taqiq; audit AYNI tx. */
async function postWalletToCashOp({
  actorUid, actorRole, userUid12, amount, opId, reason = '', approval = null, approverNote = '',
}) {
  const pcAcc = settlementLedger.passengerCreditAccount(userUid12);
  const res = await settlementLedger.postEntry(db, {
    idempotencyKey: `walletToCash:${opId}`,
    kind: 'wallet_to_cash',
    refType: 'wallet_to_cash',
    refId: opId,
    postedBy: actorUid,
    postedRole: actorRole,
    legs: [
      { account: pcAcc, dr: amount },
      { account: 'admin_cash', cr: amount },
    ],
  }, {
    mirrorBonus: true,
    walletLedgerType: 'wallet_to_cash',
    meta: { userUid: userUid12, amount, ...(approval ? { approvalId: approval.id } : {}) },
    precheck: approval
      ? (tx) => financeGuards.assertApprovalClaimedInTx(tx, approval.id, actorUid)
      : null,
    assert: ({ accounts }) => {
      const pc = accounts.get(pcAcc);
      if (pc && pc.next < 0) {
        throw new functions.https.HttpsError(
            'failed-precondition',
            'Hamyon yetarli emas (manfiy taqiqlangan)');
      }
    },
    onCommit: (tx) => {
      financeGuards.writeAuditInTx(tx, {
        action: 'wallet_to_cash', actor: actorUid, actorRole, target: userUid12, amount, opId, reason,
        extra: financeApprovalAuditExtra(approval, approverNote),
      });
      if (approval) financeGuards.markApprovedInTx(tx, approval.id, actorUid, actorRole);
    },
  });
  return { idempotent: !!res.idempotent };
}

const FINANCE_APPROVAL_RUNNERS = {
  cashExchange: postCashExchangeOp,
  walletToCash: postWalletToCashOp,
  // Runner'lar umumiy args oladi: { actorUid, actorRole, userUid12, amount, opId, reason, approval, approverNote }.
  creditSupplier: (args) => runCreditSupplierOp({
    adminUid: args.actorUid,
    adminRole: args.actorRole,
    uid: args.userUid12,
    amount: args.amount,
    dateKey: String((args.approval.params || {}).dateKey || ''),
    safeMod: String((args.approval.params || {}).module || ''),
    note: String((args.approval.params || {}).note || ''),
    productKind: String((args.approval.params || {}).productKind || ''),
    approval: args.approval,
    approverNote: args.approverNote,
  }),
  confirmPayout: (args) => runConfirmPayoutOp({
    adminUid: args.actorUid,
    adminRole: args.actorRole,
    requestId: String((args.approval.params || {}).requestId || ''),
    approval: args.approval,
    approverNote: args.approverNote,
  }),
};

async function userBonusBalance(uid) {
  const userSnap = await db.collection('users').doc(uid).get();
  return userSnap.exists
      ? (parseInt(String((userSnap.data() || {}).bonusBalance ?? 0), 10) || 0)
      : 0;
}

/**
 * Ikkinchi tasdiq kerakmi? Kerak bo'lsa so'rov yaratiladi (idempotent) va callable natijasi qaytadi;
 * kerak bo'lmasa — null (oddiy yo'l). Chegara qo'yilmagan va shu opId uchun so'rov yo'q — null
 * (avvalgi xatti-harakat, +1 o'qish). Chegara olib tashlangan bo'lsa ham kutilayotgan so'rov
 * chetlab o'tilmaydi.
 */
async function maybeRequestFinanceApproval({
  kind, action, opId, userUid12, amount, callerUid, callerRole, reason, params = null,
}) {
  const approvalId = financeGuardsLib.approvalIdOf(kind, opId);
  const existing = await db.collection(financeGuardsLib.APPROVALS_COL).doc(approvalId).get();
  if (existing.exists && (existing.data() || {}).status === 'approved') return null;
  const threshold = await financeGuards.loadThreshold();
  if (!existing.exists && !financeGuardsLib.requiresSecondApproval(threshold, amount)) return null;
  const r = await financeGuards.requestApproval({
    kind,
    action,
    opId,
    target: userUid12,
    amount,
    initiator: callerUid,
    initiatorRole: callerRole,
    reason,
    threshold,
    params,
    journalKeys: FINANCE_APPROVAL_JOURNAL_KEYS[kind](opId),
  });
  if (r.alreadyPosted || r.status === 'approved') return null;
  console.log(JSON.stringify({
    action: kind, result: 'pending_approval', userId: callerUid, approvalId: r.approvalId,
    amount, idempotent: !!r.idempotent,
  }));
  return {
    ok: true,
    pendingApproval: true,
    status: 'pending_approval',
    approvalId: r.approvalId,
    uid: userUid12,
    amount,
    threshold: r.threshold,
    idempotent: !!r.idempotent,
    messages: financeGuardsLib.MESSAGES.FINANCE_APPROVAL_PENDING,
  };
}

exports.cashExchange = functions.https.onCall(async (data, context) => {
  const { uid: callerUid, role: callerRole } = await requireCallerRole(
      context, ['superadmin', 'finance'], 'Finance role required');
  const userUid12 = canonicalUid(data && (data.phone || data.userPhone || data.uid));
  const amount = Math.trunc(Number((data && data.amount) || 0));
  const opId = String((data && data.opId) || '').trim();
  const reason = String((data && data.reason) || '').trim().slice(0, 300);
  if (!userUid12 || userUid12.length < 12) {
    throw new functions.https.HttpsError('invalid-argument', 'phone noto\'g\'ri');
  }
  if (!Number.isSafeInteger(amount) || amount <= 0) {
    throw new functions.https.HttpsError('invalid-argument', 'amount musbat butun bo\'lsin');
  }
  if (!opId || opId.length < 6) {
    throw new functions.https.HttpsError('invalid-argument', 'opId kerak');
  }
  financeGuards.assertNotSelfOperation(context, userUid12, { action: 'cashExchange', extraCallerIds: [callerUid] });
  if (!(await isIdentifiedUser(userUid12))) {
    throw new functions.https.HttpsError(
        'failed-precondition',
        'Foydalanuvchi Firestore\'da yo\'q — avval ilovada ro\'yxatdan o\'ting');
  }

  const pending = await maybeRequestFinanceApproval({
    kind: 'cashExchange', action: 'cash_exchange', opId, userUid12, amount, callerUid, callerRole, reason,
  });
  if (pending) return pending;

  const res = await postCashExchangeOp({
    actorUid: callerUid, actorRole: callerRole, userUid12, amount, opId, reason,
  });
  return {
    ok: true,
    uid: userUid12,
    amount,
    bonusBalance: await userBonusBalance(userUid12),
    idempotent: res.idempotent,
  };
});

/** Wallet → Cash: Dr passenger_credit / Cr admin_cash. Manfiy taqiqlangan. */
exports.walletToCash = functions.https.onCall(async (data, context) => {
  const { uid: callerUid, role: callerRole } = await requireCallerRole(
      context, ['superadmin', 'finance'], 'Finance role required');
  const userUid12 = canonicalUid(data && (data.phone || data.userPhone || data.uid));
  const amount = Math.trunc(Number((data && data.amount) || 0));
  const opId = String((data && data.opId) || '').trim();
  const reason = String((data && data.reason) || '').trim().slice(0, 300);
  if (!userUid12 || userUid12.length < 12) {
    throw new functions.https.HttpsError('invalid-argument', 'phone noto\'g\'ri');
  }
  if (!Number.isSafeInteger(amount) || amount <= 0) {
    throw new functions.https.HttpsError('invalid-argument', 'amount musbat butun bo\'lsin');
  }
  if (!opId || opId.length < 6) {
    throw new functions.https.HttpsError('invalid-argument', 'opId kerak');
  }
  financeGuards.assertNotSelfOperation(context, userUid12, { action: 'walletToCash', extraCallerIds: [callerUid] });
  if (!(await isIdentifiedUser(userUid12))) {
    throw new functions.https.HttpsError(
        'failed-precondition', 'Foydalanuvchi topilmadi');
  }
  // Yangi qurilma tasdiqlanganidan 24 s — naqd chiqim yopiq (ega 2026-11-28).
  await assertNotDeviceTrustLimited(userUid12);

  const pending = await maybeRequestFinanceApproval({
    kind: 'walletToCash', action: 'wallet_to_cash', opId, userUid12, amount, callerUid, callerRole, reason,
  });
  if (pending) return pending;

  const res = await postWalletToCashOp({
    actorUid: callerUid, actorRole: callerRole, userUid12, amount, opId, reason,
  });
  return {
    ok: true,
    uid: userUid12,
    amount,
    bonusBalance: await userBonusBalance(userUid12),
    idempotent: res.idempotent,
  };
});

/**
 * Ikkinchi tasdiq (ega 2026-12-07): finance/superadmin kutilayotgan cashExchange/walletToCash so'rovini
 * tasdiqlaydi (bajaradi) yoki rad etadi. Tasdiqlovchi — boshlagan xodimdan BOSHQA va maqsad hisob
 * egasi emas. Tasdiq: ijara → ledger posti (opId kalitlari) + audit + `approved` AYNI tx; xato bo'lsa
 * ijara qaytariladi. Rad etish: faqat hech bir jurnal yozilmagan bo'lsa, audit AYNI tx.
 * data: { approvalId, approve: bool, reason? }
 */
exports.adminDecideFinanceApproval = functions.https.onCall(async (data, context) => {
  const { uid: approverUid, role: approverRole } = await requireCallerRole(
      context, ['superadmin', 'finance'], 'Finance role required');
  const approvalId = String((data && data.approvalId) || '').trim();
  if (!approvalId) {
    throw new functions.https.HttpsError('invalid-argument', 'approvalId kerak');
  }
  const approve = !!(data && (data.approve === true || data.accept === true));
  const note = String((data && data.reason) || '').trim().slice(0, 300);

  if (!approve) {
    const r = await financeGuards.rejectApproval({
      approvalId,
      approverUid,
      approverRole,
      context,
      reason: note,
      journalKeysOf: (a) => (FINANCE_APPROVAL_JOURNAL_KEYS[a.kind]
        ? FINANCE_APPROVAL_JOURNAL_KEYS[a.kind](a.opId) : []),
    });
    console.log(JSON.stringify({
      action: 'adminDecideFinanceApproval', result: 'rejected', userId: approverUid, approvalId,
      idempotent: !!r.idempotent,
    }));
    return { ok: true, status: 'rejected', approvalId, idempotent: !!r.idempotent };
  }

  const claim = await financeGuards.claimApproval({ approvalId, approverUid, context });
  if (claim.done) {
    return { ok: true, status: 'approved', approvalId, idempotent: true };
  }
  const a = claim.approval;
  const runner = FINANCE_APPROVAL_RUNNERS[a.kind];
  if (!runner || !Number.isSafeInteger(a.amount) || a.amount <= 0 || !a.target || !a.opId) {
    await financeGuards.releaseApproval(approvalId);
    throw new functions.https.HttpsError('failed-precondition', 'So\'rov buzilgan',
        { errorCode: 'FINANCE_APPROVAL_INVALID' });
  }
  let res;
  try {
    if (a.kind === 'walletToCash') await assertNotDeviceTrustLimited(a.target);
    res = await runner({
      actorUid: approverUid,
      actorRole: approverRole,
      userUid12: a.target,
      amount: a.amount,
      opId: a.opId,
      reason: a.reason || '',
      approval: a,
      approverNote: note,
    });
  } catch (e) {
    await financeGuards.releaseApproval(approvalId);
    throw e;
  }
  console.log(JSON.stringify({
    action: 'adminDecideFinanceApproval', result: 'approved', userId: approverUid, approvalId,
    kind: a.kind, amount: a.amount, idempotent: !!res.idempotent,
  }));
  return {
    ok: true,
    status: 'approved',
    approvalId,
    uid: a.target,
    amount: a.amount,
    bonusBalance: await userBonusBalance(a.target),
    idempotent: !!res.idempotent,
  };
});

/** Ikkinchi tasdiq navbati (admin panel «Молия»): finance/superadmin/auditor (auditor — faqat ko'radi). */
exports.adminListFinanceApprovals = functions.https.onCall(async (data, context) => {
  await requireCallerRoles(context, ['superadmin', 'finance', 'auditor'], 'Finance role required');
  const items = await financeGuards.listApprovals({
    status: String((data && data.status) || 'pending'),
    limit: data && data.limit,
  });
  return { ok: true, items };
});

/**
 * Bir martalik: driver_float:* > 0 → passenger_credit (xuddi shu uid).
 * Manfiy float → ledger_exceptions, migratsiya qilinmaydi.
 */
exports.migrateFloatToWallet = functions.https.onCall(async (data, context) => {
  const { uid: callerUid, role: callerRole } = await requireCallerRole(
      context, ['superadmin', 'finance'], 'Finance role required');
  const dryRun = !!(data && data.dryRun);
  const snap = await db.collection(settlementLedger.COL_ACCOUNTS).get();
  const migrated = [];
  const skippedNegative = [];
  const skippedZero = [];
  // Ega 2026-12-07: operator O'Z hisobini ko'chirmaydi — boshqa moliya xodimi ishga tushirganda ko'chadi.
  const skippedSelf = [];

  for (const d of snap.docs) {
    if (!d.id.startsWith('driver_float:')) continue;
    const bal = parseInt(String((d.data() || {}).balance ?? 0), 10) || 0;
    const uid = settlementLedger.ownerUidOf(d.id);
    if (!uid) continue;
    if (financeGuardsLib.isSelfOperation(context, uid, [callerUid])) {
      skippedSelf.push({ uid, balance: bal });
      continue;
    }
    if (bal < 0) {
      skippedNegative.push({ uid, balance: bal });
      if (!dryRun) {
        await db.collection('ledger_exceptions').doc(`float_neg_migrate:${uid}`).set({
          type: 'float_negative_migration_blocked',
          driverUid: uid,
          balance: bal,
          detectedAt: admin.firestore.FieldValue.serverTimestamp(),
          resolved: false,
        }, { merge: true });
      }
      continue;
    }
    if (bal === 0) {
      skippedZero.push({ uid });
      continue;
    }
    if (dryRun) {
      migrated.push({ uid, balance: bal, dryRun: true });
      continue;
    }
    const floatAcc = settlementLedger.driverFloatAccount(uid);
    const pcAcc = settlementLedger.passengerCreditAccount(uid);
    await settlementLedger.postEntry(db, {
      idempotencyKey: `floatToWallet:${uid}`,
      kind: 'float_to_wallet_migration',
      refType: 'migration',
      refId: uid,
      postedBy: callerUid,
      postedRole: callerRole,
      legs: [
        { account: floatAcc, dr: bal },
        { account: pcAcc, cr: bal },
      ],
    }, {
      mirrorBonus: true,
      walletLedgerType: 'float_to_wallet_migration',
      meta: { uid, amount: bal },
      onCommit: (tx) => financeGuards.writeAuditInTx(tx, {
        action: 'float_to_wallet_migration', actor: callerUid, actorRole: callerRole,
        target: uid, amount: bal, opId: `floatToWallet:${uid}`,
      }),
    });
    migrated.push({ uid, balance: bal });
  }

  return {
    ok: true,
    dryRun,
    migratedCount: migrated.length,
    migrated,
    skippedNegative,
    skippedZeroCount: skippedZero.length,
    skippedSelf,
  };
});

// ─────────────────────────────────────────────────────────────────────
// Settlement Ledger — Trip settlement (Qadam 3).
//   openSettlement    — haydovchi Pending settlement yaratadi (pul ko'chmaydi)
//   confirmSettlement — yo'lovchi tasdiqlaydi → Dr driver_float / Cr
//                       passenger_credit ATOMAR post + state 'completed'
//   cancelSettlement  — yo'lovchi/haydovchi/admin bekor qiladi (Pending → Cancelled)
//
// Faqat IDENTIFIKATSIYALANGAN foydalanuvchilar (users hujjati mavjud).
// Online: float manfiyga tushmaydi (assert). To'liq dizayn:
// docs/settlement_ledger_v1_uz.md (5–7 bo'lim)
// ─────────────────────────────────────────────────────────────────────

/** Auth token'dan chaqiruvchi uid (998 + 9). */
function requireCallerUid(context) {
  if (!context || !context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Authentication required');
  }
  const uid = canonicalUid(callerPhone(context));
  if (!uid || uid.length < 12) {
    throw new functions.https.HttpsError('unauthenticated', 'Phone token required');
  }
  return uid;
}

/** Identifikatsiyalangan = `users/{uid}` hujjati mavjud. */
async function isIdentifiedUser(uid) {
  const doc = await db.collection('users').doc(uid).get();
  return doc.exists;
}

/** Payout KYC — admin tasdiqlangan yoki to'liq profil (V1 fallback). */
function payoutKycOk(userData) {
  if (!userData || typeof userData !== 'object') return false;
  if (userData.payoutKycVerified === true) return true;
  const name = String(userData.name || '').trim();
  const birthDate = userData.birthDate;
  return name.length >= 2 && birthDate != null && String(birthDate).length >= 4;
}

/**
 * Mahalliy taksi — haydovchi safarni yakunlaydi, yo'lovchi hamyon intent'i bo'yicha
 * qisman/to'liq yechiladi, qaytim miqdori qaytariladi (settlement alohida).
 */
exports.completeLocalTrip = functions.https.onCall(async (data, context) => {
  const driverUid = requireCallerUid(context);
  const tripId = String((data && data.tripId) || '').trim();
  const clientFare = Math.trunc(Number((data && data.fare) || 0));
  const cashPaid = Math.trunc(Number((data && data.cashPaid) || 0));

  if (!tripId) {
    throw new functions.https.HttpsError('invalid-argument', 'tripId kerak');
  }
  if (!Number.isInteger(cashPaid) || cashPaid < 0) {
    throw new functions.https.HttpsError('invalid-argument', 'cashPaid >= 0 bo\'lsin');
  }

  const idemRef = db.collection('wallet_idempotency').doc(`local_trip_complete_${tripId}`);
  const existing = await idemRef.get();
  // Natija faqat o'sha haydovchiga (eski idem hujjatlarida driverUid yo'q —
  // ular transaction ichida trip biriktirilishi bo'yicha tekshiriladi).
  if (existing.exists && existing.data().driverUid === driverUid) {
    return existing.data().result || { ok: true, duplicate: true };
  }

  const tripRef = db.collection('trips').doc(tripId);
  let resultPayload;

  await db.runTransaction(async (t) => {
    const idemSnap = await t.get(idemRef);
    const tripSnap = await t.get(tripRef);
    if (!tripSnap.exists) {
      throw new functions.https.HttpsError('not-found', 'Trip topilmadi');
    }
    const trip = tripSnap.data() || {};
    if (trip.taxiType !== 'local' && trip.taxiType !== 'alone') {
      throw new functions.https.HttpsError(
          'failed-precondition', 'Faqat mahalliy taksi');
    }
    const assignedDriver = String(
        trip.acceptedDriverId || trip.driverId || '').trim();
    if (assignedDriver !== driverUid) {
      throw new functions.https.HttpsError(
          'permission-denied', 'Bu safar sizga biriktirilmagan');
    }
    if (idemSnap.exists) {
      resultPayload = idemSnap.data().result;
      return;
    }
    if (trip.status === 'completed') {
      resultPayload = {
        ok: true,
        idempotent: true,
        fare: Math.trunc(Number(trip.fare || 0)),
        cashPaid: Math.trunc(Number(trip.cashPaid || 0)),
        walletPaid: Math.trunc(Number(trip.walletPaid || 0)),
        change: Math.max(
            0,
            Math.trunc(Number(trip.cashPaid || 0))
            - Math.max(0, Math.trunc(Number(trip.fare || 0))
                - Math.trunc(Number(trip.walletPaid || 0))),
        ),
      };
      t.set(idemRef, {
        type: 'completeLocalTrip',
        driverUid,
        result: resultPayload,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      return;
    }
    if (trip.status !== 'accepted') {
      throw new functions.https.HttpsError(
          'failed-precondition', `Trip holati: ${trip.status}`);
    }

    // Asosiy qoida (ega qarori 2026-10-07): yo'lkira SERVERDA qotiriladi
    // (`local_taxi.js`, fareSource == 'server'). Eski ilovalar yaratgan trip'lar
    // (server narxisiz) — o'tish davri: haydovchi narxi, lekin HAMYON YECHILMAYDI
    // (klient yozgan narx/intent'ga pul ishonilmaydi — qoida 18).
    const serverPriced = trip.fareSource === 'server';
    const lockedFare = Math.trunc(Number(trip.lockedFare || 0));
    const fare = serverPriced ? lockedFare : (lockedFare > 0 ? lockedFare : clientFare);
    if (!Number.isInteger(fare) || fare <= 0) {
      throw new functions.https.HttpsError(
          'invalid-argument',
          serverPriced
            ? 'lockedFare noto\'g\'ri'
            : 'Avval manzilni belgilab yo\'lkirani qulflang yoki fare yuboring');
    }

    const passengerUid = canonicalUid(trip.userPhone || '');
    const walletIntent = Math.max(
        0, Math.trunc(Number(trip.passengerWalletIntent || 0)));
    let walletPaid = 0;

    if (serverPriced && walletIntent > 0 && passengerUid.length >= 12
        && passengerUid !== driverUid) {
      const userRef = db.collection('users').doc(passengerUid);
      const userSnap = await t.get(userRef);
      if (!userSnap.exists) {
        throw new functions.https.HttpsError(
            'failed-precondition', 'Yo\'lovchi identifikatsiyadan o\'tmagan');
      }
      const balance = Math.trunc(
          Number((userSnap.data() || {}).bonusBalance || 0));
      walletPaid = Math.min(walletIntent, fare, balance);
      if (walletPaid > 0) {
        // Ega qarori 2026-10-07: hamyon qismi HAYDOVCHI HAMYONIGA
        // (Dr passenger_credit:yo'lovchi / Cr passenger_credit:haydovchi).
        const idempotencyKey = `trip_wallet_${tripId}`;
        const bonusCtx = await settlementLedger.prepareBonusInTx(
            t, db, passengerUid, {
              idempotencyKey,
              fundingAccount: settlementLedger.passengerCreditAccount(driverUid),
            });
        const driverUserRef = db.collection('users').doc(driverUid);
        const nextBal = balance - walletPaid;
        t.set(userRef, {
          bonusBalance: nextBal,
          balanceUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
        }, { merge: true });
        t.set(userRef.collection('wallet_ledger').doc(), {
          type: 'local_taxi_debit',
          amount: -walletPaid,
          module: 'local_taxi',
          refType: 'trip',
          refId: tripId,
          meta: { driverUid },
          createdAt: admin.firestore.FieldValue.serverTimestamp(),
          createdBy: 'completeLocalTrip',
        });
        t.set(driverUserRef, {
          bonusBalance: admin.firestore.FieldValue.increment(walletPaid),
          balanceUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
        }, { merge: true });
        t.set(driverUserRef.collection('wallet_ledger').doc(), {
          type: 'local_taxi_credit',
          amount: walletPaid,
          module: 'local_taxi',
          refType: 'trip',
          refId: tripId,
          meta: { passengerUid },
          createdAt: admin.firestore.FieldValue.serverTimestamp(),
          createdBy: 'completeLocalTrip',
        });
        settlementLedger.commitBonusInTx(t, bonusCtx, {
          delta: -walletPaid,
          kind: 'local_taxi_debit',
          refType: 'trip',
          refId: tripId,
          meta: { module: 'local_taxi', driverUid, passengerUid },
          postedBy: driverUid,
          postedRole: 'driver',
        });
      }
    }

    const cashDue = Math.max(0, fare - walletPaid);
    const change = Math.max(0, cashPaid - cashDue);

    t.update(tripRef, {
      status: 'completed',
      fare,
      cashPaid,
      walletPaid,
      completedAt: admin.firestore.FieldValue.serverTimestamp(),
    });

    if (assignedDriver) {
      t.set(
          db.collection('drivers').doc(assignedDriver),
          {
            isBusy: false,
            updatedAt: admin.firestore.FieldValue.serverTimestamp(),
          },
          { merge: true },
      );
    }

    resultPayload = {
      ok: true,
      fare,
      cashPaid,
      walletPaid,
      cashDue,
      change,
      serverPriced,
    };
    t.set(idemRef, {
      type: 'completeLocalTrip',
      driverUid,
      result: resultPayload,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  });

  try {
    const tripSnap = await tripRef.get();
    const phone = (tripSnap.data() || {}).userPhone || '';
    await resetLocalTaxiCancelBlock(phone);
  } catch (e) {
    console.error('resetLocalTaxiCancelBlock failed:', e);
  }

  return resultPayload || { ok: true };
});

/**
 * Settlement'ning «xo'jayin» hujjati (trip yoki shaharlararo bron) shu
 * haydovchinikimi. Hamyon auditi O-7/O-8: avval `settlementId/State/Amount`
 * istalgan trip/bron'ga yozilardi (begona reys holatini buzish).
 */
function settlementHostDriverUid(snap, kind) {
  const d = snap.data() || {};
  const raw = kind === 'booking'
    ? (d.driverPhone || d.driverId)
    : (d.acceptedDriverId || d.driverId);
  return canonicalUid(String(raw || ''));
}

exports.openSettlement = functions.https.onCall(async (data, context) => {
  const driverUid = requireCallerUid(context);
  const passengerUid = canonicalUid(data && (data.passengerUid || data.passengerPhone));
  const tripId = String((data && data.tripId) || '').trim();
  const opId = String((data && data.opId) || '').trim();
  const totalChange = Math.trunc(Number((data && data.totalChange) || 0));
  const cashGiven = Math.trunc(Number((data && data.cashGiven) || 0));
  const settlementAmount = totalChange - cashGiven;

  if (!passengerUid || passengerUid.length < 12) {
    throw new functions.https.HttpsError('invalid-argument', 'passengerUid noto\'g\'ri');
  }
  if (passengerUid === driverUid) {
    throw new functions.https.HttpsError('invalid-argument', 'driver == passenger');
  }
  if (!tripId) {
    throw new functions.https.HttpsError('invalid-argument', 'tripId kerak');
  }
  if (!opId || opId.length < 6) {
    throw new functions.https.HttpsError('invalid-argument', 'opId (idempotency key) kerak');
  }
  if (!Number.isInteger(totalChange) || totalChange <= 0) {
    throw new functions.https.HttpsError('invalid-argument', 'totalChange musbat bo\'lsin');
  }
  if (!Number.isInteger(cashGiven) || cashGiven < 0) {
    throw new functions.https.HttpsError('invalid-argument', 'cashGiven >= 0 bo\'lsin');
  }
  if (!Number.isInteger(settlementAmount) || settlementAmount <= 0) {
    throw new functions.https.HttpsError(
        'invalid-argument', 'settlementAmount musbat bo\'lsin (cashGiven < totalChange)');
  }

  if (!(await isIdentifiedUser(driverUid))) {
    throw new functions.https.HttpsError(
        'failed-precondition', 'Haydovchi identifikatsiyadan o\'tmagan');
  }
  if (!(await isIdentifiedUser(passengerUid))) {
    throw new functions.https.HttpsError(
        'failed-precondition', 'Yo\'lovchi identifikatsiyadan o\'tmagan');
  }

  // Qaytim haydovchi HAMYONIDAN (passenger_credit) — manfiy taqiqlangan.
  const driverUser = await db.collection('users').doc(driverUid).get();
  const walletBalance = driverUser.exists
      ? (parseInt(String((driverUser.data() || {}).bonusBalance ?? 0), 10) || 0)
      : 0;
  if (walletBalance < settlementAmount) {
    throw new functions.https.HttpsError(
        'failed-precondition',
        'Hamyon yetarli emas — qolganini naqd qaytaring yoki Cash Exchange qiling');
  }

  const ref = db.collection(settlementLedger.COL_SETTLEMENTS).doc(opId);
  const tripRef = db.collection('trips').doc(tripId);
  const bookingRef = db.collection('intercity_bookings').doc(tripId);
  const created = await db.runTransaction(async (tx) => {
    const ex = await tx.get(ref);
    if (ex.exists) {
      // Idempotent javob faqat O'SHA haydovchiga (O-7): opId oldindan
      // ma'lum (`settle_trip_{tripId}`) — begona uni egallab olmasin.
      if (String((ex.data() || {}).driverUid || '') !== driverUid) {
        throw new functions.https.HttpsError(
            'permission-denied', 'Settlement boshqa haydovchiga tegishli',
            { errorCode: 'SETTLEMENT_ID_TAKEN' });
      }
      return false; // idempotent
    }
    const [tripSnap, bookSnap] = await Promise.all([
      tx.get(tripRef), tx.get(bookingRef),
    ]);
    tx.set(ref, {
      tripId,
      driverUid,
      passengerUid,
      totalChange,
      cashGiven,
      settlementAmount,
      state: 'pending',
      createdBy: driverUid,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      journalEntryId: '',
    });
    const hostPatch = {
      settlementId: opId,
      settlementState: 'pending',
      settlementAmount,
    };
    // Faqat shu haydovchining reysi/broniga (O-7).
    if (tripSnap.exists && settlementHostDriverUid(tripSnap, 'trip') === driverUid) {
      tx.set(tripRef, hostPatch, { merge: true });
    } else if (bookSnap.exists && settlementHostDriverUid(bookSnap, 'booking') === driverUid) {
      tx.set(bookingRef, hostPatch, { merge: true });
    }
    return true;
  });

  return {
    ok: true,
    idempotent: !created,
    settlementId: opId,
    state: 'pending',
    settlementAmount,
    walletBalance,
  };
});

exports.confirmSettlement = functions.https.onCall(async (data, context) => {
  const callerUid = requireCallerUid(context);
  const settlementId = String((data && data.settlementId) || '').trim();
  if (!settlementId) {
    throw new functions.https.HttpsError('invalid-argument', 'settlementId kerak');
  }

  const sref = db.collection(settlementLedger.COL_SETTLEMENTS).doc(settlementId);
  const snap = await sref.get();
  if (!snap.exists) {
    throw new functions.https.HttpsError('not-found', 'Settlement topilmadi');
  }
  const s = snap.data() || {};
  if (s.passengerUid !== callerUid) {
    throw new functions.https.HttpsError(
        'permission-denied', 'Faqat yo\'lovchi tasdiqlay oladi');
  }
  if (s.state !== 'pending') {
    throw new functions.https.HttpsError(
        'failed-precondition', `Settlement holati: ${s.state} (pending kerak)`);
  }
  const amount = Math.trunc(Number(s.settlementAmount || 0));
  if (!Number.isInteger(amount) || amount <= 0) {
    throw new functions.https.HttpsError('failed-precondition', 'settlementAmount noto\'g\'ri');
  }

  // Haydovchi hamyonidan → yo'lovchi hamyoniga (ikkala passenger_credit).
  const driverPc = settlementLedger.passengerCreditAccount(s.driverUid);
  const passPc = settlementLedger.passengerCreditAccount(s.passengerUid);
  const res = await settlementLedger.postEntry(db, {
    idempotencyKey: `settle:${settlementId}`,
    kind: 'trip_settlement',
    refType: 'settlement',
    refId: settlementId,
    postedBy: callerUid,
    postedRole: 'passenger',
    legs: [
      { account: driverPc, dr: amount },
      { account: passPc, cr: amount },
    ],
  }, {
    mirrorBonus: true,
    meta: { tripId: s.tripId, settlementId, driverUid: s.driverUid },
    precheck: async (tx) => {
      const fresh = await tx.get(sref);
      const fd = fresh.exists ? (fresh.data() || {}) : {};
      if (!fresh.exists || fd.state !== 'pending') {
        throw new functions.https.HttpsError(
            'failed-precondition', 'Settlement endi pending emas');
      }
      let hostPatchRef = null;
      if (fd.tripId) {
        const tripRef = db.collection('trips').doc(fd.tripId);
        const bookingRef = db.collection('intercity_bookings').doc(fd.tripId);
        const [tripSnap, bookSnap] = await Promise.all([
          tx.get(tripRef), tx.get(bookingRef),
        ]);
        // Faqat settlement haydovchisining reysi/broniga (O-7).
        if (tripSnap.exists && settlementHostDriverUid(tripSnap, 'trip') === fd.driverUid) {
          hostPatchRef = tripRef;
        } else if (bookSnap.exists
            && settlementHostDriverUid(bookSnap, 'booking') === fd.driverUid) {
          hostPatchRef = bookingRef;
        }
      }
      return { fd, hostPatchRef };
    },
    assert: ({ accounts }) => {
      const da = accounts.get(driverPc);
      if (da && da.next < 0) {
        throw new functions.https.HttpsError(
            'failed-precondition',
            'Haydovchi hamyoni yetarli emas (manfiy taqiqlangan)');
      }
    },
    onCommit: (tx, { entryId, pre }) => {
      tx.update(sref, {
        state: 'completed',
        confirmedAt: admin.firestore.FieldValue.serverTimestamp(),
        completedAt: admin.firestore.FieldValue.serverTimestamp(),
        journalEntryId: entryId,
      });
      const hostPatchRef = pre && pre.hostPatchRef;
      if (hostPatchRef) {
        tx.set(hostPatchRef, { settlementState: 'completed' }, { merge: true });
      }
      const passRef = db.collection('users').doc(s.passengerUid);
      const drvRef = db.collection('users').doc(s.driverUid);
      tx.set(passRef.collection('wallet_ledger').doc(), {
        type: 'settlement_credit',
        amount,
        module: 'taxi',
        refType: 'settlement',
        refId: settlementId,
        meta: { tripId: s.tripId, driverUid: s.driverUid },
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
        createdBy: 'confirmSettlement',
      });
      tx.set(drvRef.collection('wallet_ledger').doc(), {
        type: 'settlement_debit',
        amount: -amount,
        module: 'taxi',
        refType: 'settlement',
        refId: settlementId,
        meta: { tripId: s.tripId, passengerUid: s.passengerUid },
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
        createdBy: 'confirmSettlement',
      });
    },
  });

  return {
    ok: true,
    idempotent: res.idempotent,
    settlementId,
    state: 'completed',
    amount,
  };
});

exports.cancelSettlement = functions.https.onCall(async (data, context) => {
  const callerUid = requireCallerUid(context);
  const settlementId = String((data && data.settlementId) || '').trim();
  const reason = String((data && data.reason) || '').slice(0, 200);
  if (!settlementId) {
    throw new functions.https.HttpsError('invalid-argument', 'settlementId kerak');
  }

  const sref = db.collection(settlementLedger.COL_SETTLEMENTS).doc(settlementId);
  const callerRoleDoc = await db.collection('users').doc(callerUid).get();
  const callerRole = (callerRoleDoc.data() || {}).role || 'user';
  const isAdminCaller = ['admin', 'superadmin', 'finance'].includes(callerRole);

  await db.runTransaction(async (tx) => {
    const snap = await tx.get(sref);
    if (!snap.exists) {
      throw new functions.https.HttpsError('not-found', 'Settlement topilmadi');
    }
    const s = snap.data() || {};
    if (!isAdminCaller
        && s.passengerUid !== callerUid
        && s.driverUid !== callerUid) {
      throw new functions.https.HttpsError(
          'permission-denied', 'Faqat tomonlar yoki admin bekor qiladi');
    }
    if (s.state !== 'pending') {
      throw new functions.https.HttpsError(
          'failed-precondition', `Settlement holati: ${s.state} (pending kerak)`);
    }
    // Avval HAMMA o'qish, keyin yozish — aks holda Firestore tranzaksiyani
    // rad etadi (tripId har doim bor → bekor qilish umuman ishlamas edi).
    let hostPatchRef = null;
    if (s.tripId) {
      const tripRef = db.collection('trips').doc(s.tripId);
      const bookingRef = db.collection('intercity_bookings').doc(s.tripId);
      const [tripSnap, bookSnap] = await Promise.all([
        tx.get(tripRef), tx.get(bookingRef),
      ]);
      // Faqat settlement haydovchisining reysi/broniga (O-7).
      if (tripSnap.exists && settlementHostDriverUid(tripSnap, 'trip') === s.driverUid) {
        hostPatchRef = tripRef;
      } else if (bookSnap.exists
          && settlementHostDriverUid(bookSnap, 'booking') === s.driverUid) {
        hostPatchRef = bookingRef;
      }
    }
    tx.update(sref, {
      state: 'cancelled',
      cancelledAt: admin.firestore.FieldValue.serverTimestamp(),
      cancelledBy: callerUid,
      cancelReason: reason,
    });
    if (hostPatchRef) {
      tx.set(hostPatchRef, { settlementState: 'cancelled' }, { merge: true });
    }
  });

  return { ok: true, settlementId, state: 'cancelled' };
});

// ─────────────────────────────────────────────────────────────────────
// Settlement Ledger — Deferred (offline-lite, Qadam 4).
//   submitDeferredSettlement — haydovchi internet qaytgach, naqd qaytara
//     olmagan qaytimni post qiladi. Float MANFIYGA tushishi mumkin (qarz),
//     ammo FAQAT headroom ichida: floor = -(oxirgi depozit %i). Floordan
//     oshsa → rad (naqd/top-up shart). Float < 0 bo'lsa → haydovchi BLOK
//     (yangi trip yo'q) + reconcile taymeri (deferredTimeoutHours).
//   settlementDeferredWatch — muddati o'tgan manfiy floatlarni
//     ledger_exceptions ga belgilaydi (finance ko'rishi uchun).
//
// Faqat IDENTIFIKATSIYALANGAN tomonlar. Yo'lovchi onlayn tasdiqlay olmagani
// uchun haydovchi ATTESTATSIYA qiladi (V1, ishonchli kontur).
// To'liq dizayn: docs/settlement_ledger_v1_uz.md (7-bo'lim)
// ─────────────────────────────────────────────────────────────────────
exports.submitDeferredSettlement = functions.https.onCall(async (data, context) => {
  const driverUid = requireCallerUid(context);
  const passengerUid = canonicalUid(data && (data.passengerUid || data.passengerPhone));
  const tripId = String((data && data.tripId) || '').trim();
  const opId = String((data && data.opId) || '').trim();
  const settlementAmount = Math.trunc(Number((data && data.settlementAmount) || 0));

  if (!passengerUid || passengerUid.length < 12) {
    throw new functions.https.HttpsError('invalid-argument', 'passengerUid noto\'g\'ri');
  }
  if (passengerUid === driverUid) {
    throw new functions.https.HttpsError('invalid-argument', 'driver == passenger');
  }
  if (!tripId) {
    throw new functions.https.HttpsError('invalid-argument', 'tripId kerak');
  }
  if (!opId || opId.length < 6) {
    throw new functions.https.HttpsError('invalid-argument', 'opId (idempotency key) kerak');
  }
  if (!Number.isInteger(settlementAmount) || settlementAmount <= 0) {
    throw new functions.https.HttpsError('invalid-argument', 'settlementAmount musbat bo\'lsin');
  }
  if (!(await isIdentifiedUser(driverUid))) {
    throw new functions.https.HttpsError(
        'failed-precondition', 'Haydovchi identifikatsiyadan o\'tmagan');
  }
  if (!(await isIdentifiedUser(passengerUid))) {
    throw new functions.https.HttpsError(
        'failed-precondition', 'Yo\'lovchi identifikatsiyadan o\'tmagan');
  }

  // Deferred ham hamyondan — manfiy taqiqlangan (float headroom yo'q).
  const driverUser = await db.collection('users').doc(driverUid).get();
  const walletBalance = driverUser.exists
      ? (parseInt(String((driverUser.data() || {}).bonusBalance ?? 0), 10) || 0)
      : 0;
  if (walletBalance < settlementAmount) {
    throw new functions.https.HttpsError(
        'failed-precondition',
        'Hamyon yetarli emas — manfiy deferred taqiqlangan');
  }

  const sref = db.collection(settlementLedger.COL_SETTLEMENTS).doc(opId);
  const tripRef = db.collection('trips').doc(tripId);
  const bookingRef = db.collection('intercity_bookings').doc(tripId);
  const driverPc = settlementLedger.passengerCreditAccount(driverUid);
  const passPc = settlementLedger.passengerCreditAccount(passengerUid);

  let resultNext = 0;
  const res = await settlementLedger.postEntry(db, {
    idempotencyKey: `settle:${opId}`,
    kind: 'trip_settlement_deferred',
    refType: 'settlement',
    refId: opId,
    postedBy: driverUid,
    postedRole: 'driver',
    legs: [
      { account: driverPc, dr: settlementAmount },
      { account: passPc, cr: settlementAmount },
    ],
  }, {
    mirrorBonus: true,
    meta: { tripId, settlementId: opId, driverUid, deferred: true },
    precheck: async (tx) => {
      const [tripSnap, bookSnap, setSnap] = await Promise.all([
        tx.get(tripRef), tx.get(bookingRef), tx.get(sref),
      ]);
      // Hamyon auditi O-8: avval settlement holati o'qilmasdi — bekor
      // qilingan settlement `merge` bilan `completed` bo'lib «tirilardi»,
      // begona tomonlar/summa bilan mavjud yozuv ustidan yozilardi.
      if (setSnap.exists) {
        const s = setSnap.data() || {};
        if (s.state === 'cancelled') {
          throw new functions.https.HttpsError(
              'failed-precondition', 'Settlement bekor qilingan',
              { errorCode: 'SETTLEMENT_CANCELLED' });
        }
        if (String(s.driverUid || '') !== driverUid
            || String(s.passengerUid || '') !== passengerUid
            || String(s.tripId || '') !== tripId
            || Number(s.settlementAmount) !== settlementAmount) {
          throw new functions.https.HttpsError(
              'failed-precondition', 'Settlement ma\'lumoti mos emas',
              { errorCode: 'SETTLEMENT_MISMATCH' });
        }
      }
      // Faqat shu haydovchining reysi/broniga yoziladi.
      let hostPatchRef = null;
      if (tripSnap.exists && settlementHostDriverUid(tripSnap, 'trip') === driverUid) {
        hostPatchRef = tripRef;
      } else if (bookSnap.exists && settlementHostDriverUid(bookSnap, 'booking') === driverUid) {
        hostPatchRef = bookingRef;
      }
      return { hostPatchRef, existed: setSnap.exists };
    },
    assert: ({ accounts }) => {
      const da = accounts.get(driverPc);
      if (da && da.next < 0) {
        throw new functions.https.HttpsError(
            'failed-precondition',
            'Hamyon yetarli emas (manfiy taqiqlangan)');
      }
    },
    onCommit: (tx, { entryId, balances, pre }) => {
      resultNext = balances[driverPc] || 0;
      // openSettlement yozgan asl totalChange/cashGiven/createdAt saqlanadi.
      const base = (pre && pre.existed) ? {} : {
        tripId,
        driverUid,
        passengerUid,
        totalChange: settlementAmount,
        cashGiven: 0,
        settlementAmount,
        createdBy: driverUid,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
      };
      tx.set(sref, {
        ...base,
        state: 'completed',
        origin: 'deferred',
        attestedBy: 'driver',
        completedAt: admin.firestore.FieldValue.serverTimestamp(),
        journalEntryId: entryId,
      }, { merge: true });
      const hostPatchRef = pre && pre.hostPatchRef;
      if (hostPatchRef) {
        tx.set(hostPatchRef, {
          settlementId: opId,
          settlementState: 'completed',
          settlementAmount,
        }, { merge: true });
      }
      tx.set(db.collection('users').doc(driverUid),
          { settlementBlocked: false }, { merge: true });
      tx.set(db.collection('users').doc(passengerUid).collection('wallet_ledger').doc(), {
        type: 'settlement_credit',
        amount: settlementAmount,
        module: 'taxi',
        refType: 'settlement',
        refId: opId,
        meta: { tripId, driverUid, deferred: true },
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
        createdBy: 'submitDeferredSettlement',
      });
      tx.set(db.collection('users').doc(driverUid).collection('wallet_ledger').doc(), {
        type: 'settlement_debit',
        amount: -settlementAmount,
        module: 'taxi',
        refType: 'settlement',
        refId: opId,
        meta: { tripId, passengerUid, deferred: true },
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
        createdBy: 'submitDeferredSettlement',
      });
    },
  });

  return {
    ok: true,
    idempotent: res.idempotent,
    settlementId: opId,
    state: 'completed',
    amount: settlementAmount,
    walletBalance: res.idempotent ? walletBalance : resultNext,
    blocked: false,
  };
});

// Muddati o'tgan deferred qarzlarni (manfiy float) belgilaydi — finance ko'rishi uchun.
exports.settlementDeferredWatch = functions.runWith(fnCaps.scheduler()).pubsub
    .schedule('every 6 hours')
    .timeZone('Asia/Tashkent')
    .onRun(async () => {
      const now = Date.now();
      const snap = await db.collection(settlementLedger.COL_ACCOUNTS)
          .where('blocked', '==', true)
          .get();
      const batch = db.batch();
      let n = 0;
      snap.forEach((d) => {
        const a = d.data() || {};
        if (!d.id.startsWith('driver_float:')) return;
        const to = a.deferredTimeoutAt && a.deferredTimeoutAt.toMillis
            ? a.deferredTimeoutAt.toMillis() : null;
        if ((a.balance || 0) < 0 && to && to <= now) {
          const uid = a.ownerUid || d.id.split(':').slice(1).join(':');
          batch.set(db.collection('ledger_exceptions').doc(`deferred_timeout:${uid}`), {
            type: 'deferred_timeout',
            driverUid: uid,
            balance: a.balance || 0,
            deferredTimeoutAt: a.deferredTimeoutAt,
            detectedAt: admin.firestore.FieldValue.serverTimestamp(),
            resolved: false,
          }, { merge: true });
          n++;
        }
      });
      if (n > 0) await batch.commit();
      console.log(`settlementDeferredWatch: ${n} timed-out deferred debt(s)`);
      return null;
    });

// ═══════════════════════════════════════════════════════════════════════════
// TANISHUV / TURMUSH O'RTOG'I IZLASH (Dating)
// ═══════════════════════════════════════════════════════════════════════════

function datingCallerUid(context) {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Login required');
  }
  const uid = canonicalUid(callerPhone(context));
  if (!uid || uid.length < 12) {
    throw new functions.https.HttpsError('unauthenticated', 'Phone token required');
  }
  return uid;
}

function datingMatchId(a, b) {
  return [a, b].sort().join('__');
}

/** Foydalanuvchi dating profilini saqlash → status pending (admin tasdiqlaydi). */
exports.saveDatingProfile = functions.https.onCall(async (data, context) => {
  const uid = datingCallerUid(context);
  const gender = String(data.gender || '');
  if (!['male', 'female'].includes(gender)) {
    throw new functions.https.HttpsError('invalid-argument', 'gender male/female');
  }
  const displayName = String(data.displayName || '').trim().slice(0, 60);
  if (displayName.length < 2) {
    throw new functions.https.HttpsError('invalid-argument', 'displayName required');
  }
  const birthYear = parseInt(String(data.birthYear ?? 0), 10);
  const nowYear = new Date().getFullYear();
  if (!Number.isFinite(birthYear) ||
      birthYear < nowYear - 80 || birthYear > nowYear - 18) {
    throw new functions.https.HttpsError('invalid-argument', '18+ va realistik yosh');
  }
  const photosIn = Array.isArray(data.photos) ? data.photos : [];
  const photos = photosIn
    .filter((p) => p && typeof p.url === 'string')
    .slice(0, 6)
    .map((p) => ({ url: String(p.url), path: String(p.path || '').trim() }));
  // Йўл (S1, аудит 2026-12-07): фақат ўз папкаси `dating/{uid}/…` (илова шу ерга юклайди, storage.rules
  // ҳам фақат шуни рухсат беради). Аввал ҳар қандай йўл сақланиб, профил/ҳисоб ўчирилганда Admin SDK
  // ўша файлни ўчирарди — бегона файлни ўчириш мумкин эди. Бўш йўл (эски ёзувлар) — аввалгидек.
  if (photos.some((p) => p.path && !ownedStoragePath(p.path, 'dating', uid))) {
    throw new functions.https.HttpsError('invalid-argument', 'DATING_PHOTO_PATH_INVALID');
  }
  if (photos.length === 0) {
    throw new functions.https.HttpsError('invalid-argument', 'Kamida 1 ta real foto');
  }

  const myAge = nowYear - birthYear;
  const ref = db.collection('dating_profiles').doc(uid);
  const prev = await ref.get();
  const prevData = prev.data() || {};
  // Админ блоклаган профилни эгаси қайта сақлаб очиб юбора олмасин:
  // аввал ҳар сақлашда `status` pending/approved бўлиб, блок бекор бўларди
  // (таҳрир тугмасини фақат UI яширарди).
  if (prevData.status === 'blocked') {
    throw new functions.https.HttpsError(
        'permission-denied', 'DATING_PROFILE_BLOCKED');
  }
  const autoApprove = await isDatingAutoApproveEnabled();
  const status = autoApprove ? 'approved' : 'pending';
  const defaultPrefMin = Math.max(18, myAge - 15);
  const defaultPrefMax = Math.min(80, myAge + 15);
  await ref.set({
    userId: uid,
    displayName,
    gender,
    birthYear,
    about: String(data.about || '').trim().slice(0, 1000),
    city: String(data.city || '').trim().slice(0, 80),
    maritalStatus: String(data.maritalStatus || '').slice(0, 20),
    education: String(data.education || '').trim().slice(0, 120),
    job: String(data.job || '').trim().slice(0, 120),
    photos,
    status,
    rejectionReason: '',
    ...(autoApprove
      ? {
        moderatedBy: 'auto',
        moderatedAt: admin.firestore.FieldValue.serverTimestamp(),
        autoApproved: true,
      }
      : {}),
    active: prev.exists ? (prev.data().active !== false) : true,
    prefMinAge: prev.exists
      ? (Number(prevData.prefMinAge) || defaultPrefMin)
      : defaultPrefMin,
    prefMaxAge: prev.exists
      ? (Number(prevData.prefMaxAge) || defaultPrefMax)
      : defaultPrefMax,
    lastActive: admin.firestore.FieldValue.serverTimestamp(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    ...(prev.exists
      ? {}
      : { createdAt: admin.firestore.FieldValue.serverTimestamp() }),
  }, { merge: true });
  return { ok: true, status };
});

/** Dating profilni faollashtirish/pauza (statusga tegmaydi). */
exports.setDatingActive = functions.https.onCall(async (data, context) => {
  const uid = datingCallerUid(context);
  const active = data.active === true;
  const ref = db.collection('dating_profiles').doc(uid);
  const snap = await ref.get();
  if (!snap.exists) {
    throw new functions.https.HttpsError('not-found', 'Profil yoq');
  }
  await ref.set({
    active,
    lastActive: admin.firestore.FieldValue.serverTimestamp(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  }, { merge: true });
  return { ok: true, active };
});

/** Tavsiya ёш oralig‘i (18–80, foydalanuvchi tanlaydi). */
exports.setDatingAgePreference = functions.https.onCall(async (data, context) => {
  const uid = datingCallerUid(context);
  const minAge = parseInt(String(data.minAge ?? 0), 10);
  const maxAge = parseInt(String(data.maxAge ?? 0), 10);
  if (!Number.isFinite(minAge) || !Number.isFinite(maxAge)) {
    throw new functions.https.HttpsError('invalid-argument', 'yosh notogri');
  }
  const lo = Math.min(minAge, maxAge);
  const hi = Math.max(minAge, maxAge);
  if (lo < 18 || hi > 80) {
    throw new functions.https.HttpsError(
      'invalid-argument', 'yosh oralig\'i 18–80 oralig\'ida bo\'lishi kerak');
  }
  const ref = db.collection('dating_profiles').doc(uid);
  const snap = await ref.get();
  if (!snap.exists) {
    throw new functions.https.HttpsError('not-found', 'Profil yoq');
  }
  await ref.set({
    prefMinAge: lo,
    prefMaxAge: hi,
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  }, { merge: true });
  return { ok: true, prefMinAge: lo, prefMaxAge: hi };
});

/**
 * `dating_profiles_public/{uid}` — bosh sahifadagi 9-bo'lim uchun OCHIQ
 * ko'chirma. Faqat ism, jins va tug'ilgan yil. Foto, shahar, "haqida",
 * ish, ma'lumot va oilaviy holat BU YERGA TUSHMAYDI.
 *
 * Sabab: Firestore hujjatning bir qismini qaytara olmaydi — bo'lim faqat
 * ism va yoshni chizsa ham, to'liq hujjat baribir qurilmaga yetib borardi.
 * Endi bo'lim shu ko'chirmani o'qiydi, to'liq `dating_profiles` esa faqat
 * o'z profili tasdiqlangan foydalanuvchilarga ochiq (firestore.rules).
 *
 * Yozuv faqat `status == 'approved' && active != false` bo'lganda turadi;
 * pauza, rad etish, blok yoki profil o'chirilganda — o'chiriladi.
 */
exports.onDatingProfileWriteSyncPublic = functions.runWith(fnCaps.trigger()).firestore
  .document('dating_profiles/{uid}')
  .onWrite(async (change, context) => {
    const uid = context.params.uid;
    const ref = db.collection('dating_profiles_public').doc(uid);
    const after = change.after.exists ? (change.after.data() || {}) : null;
    const visible = !!after
      && after.status === 'approved'
      && after.active !== false;

    if (!visible) {
      await ref.delete();
      return null;
    }

    await ref.set({
      displayName: String(after.displayName || '').slice(0, 60),
      gender: String(after.gender || ''),
      birthYear: Number(after.birthYear) || 0,
      lastActive: after.lastActive
        || admin.firestore.FieldValue.serverTimestamp(),
    });
    return null;
  });

async function deleteDatingSubcollection(parentRef, subName) {
  // eslint-disable-next-line no-constant-condition
  while (true) {
    const snap = await parentRef.collection(subName).limit(400).get();
    if (snap.empty) break;
    const stats = {};
    await batchDeleteDocs(snap.docs, stats, 'n');
    if (snap.size < 400) break;
  }
}

async function deleteDatingQueryDocs(buildQuery) {
  // eslint-disable-next-line no-constant-condition
  while (true) {
    const snap = await buildQuery();
    if (snap.empty) break;
    const stats = {};
    await batchDeleteDocs(snap.docs, stats, 'n');
    if (snap.size < 400) break;
  }
}

async function deleteDatingStorageForUser(uid, photos) {
  const bucket = admin.storage().bucket();
  const paths = new Set();
  for (const p of photos || []) {
    // Ҳимоя қатлами (S1): эски ҳужжатларда бегона йўл бўлиши мумкин — фақат ўз папкаси ўчирилади.
    const path = ownedStoragePath((p || {}).path, 'dating', uid);
    if (path) paths.add(path);
  }
  for (const path of paths) {
    try {
      await bucket.file(path).delete();
    } catch (_) { /* noop */ }
  }
  try {
    const [files] = await bucket.getFiles({ prefix: `dating/${uid}/` });
    await Promise.all(files.map((f) => f.delete().catch(() => {})));
  } catch (e) {
    console.error('deleteDatingStorageForUser:', e.message || e);
  }
}

/** Foydalanuvchi o'z tanishuv profilini butunlay o'chiradi. */
exports.deleteDatingProfile = functions.https.onCall(async (data, context) => {
  const uid = datingCallerUid(context);
  const ref = db.collection('dating_profiles').doc(uid);
  const snap = await ref.get();
  if (!snap.exists) {
    return { ok: true, alreadyDeleted: true };
  }
  const profile = snap.data() || {};

  await deleteDatingStorageForUser(uid, profile.photos);

  await deleteDatingQueryDocs(() => db.collection('dating_interests')
    .where('fromId', '==', uid).limit(400).get());
  await deleteDatingQueryDocs(() => db.collection('dating_interests')
    .where('toId', '==', uid).limit(400).get());

  // eslint-disable-next-line no-constant-condition
  while (true) {
    const matchSnap = await db.collection('dating_matches')
      .where('users', 'array-contains', uid)
      .limit(40)
      .get();
    if (matchSnap.empty) break;
    for (const mdoc of matchSnap.docs) {
      await deleteDatingSubcollection(mdoc.ref, 'messages');
      await mdoc.ref.delete();
    }
  }

  const blockList = db.collection('dating_blocks').doc(uid).collection('list');
  await deleteDatingQueryDocs(() => blockList.limit(400).get());
  try {
    await db.collection('dating_blocks').doc(uid).delete();
  } catch (_) { /* noop */ }

  await ref.delete();
  return { ok: true };
});

/** Admin: dating profil moderatsiyasi (approve/reject/block). */
exports.adminModerateDatingProfile =
  functions.https.onCall(async (data, context) => {
    const adminUid = await requireCallerRoles(
      context, ADMIN_PANEL_ROLES, 'Admin role required'); // dispatcher ЭМАС (эга 2026-12-07)
    const userId = canonicalUid(String(data.userId || ''));
    const action = String(data.action || '');
    if (!['approve', 'reject', 'block'].includes(action)) {
      throw new functions.https.HttpsError('invalid-argument', 'bad action');
    }
    const reason = String(data.reason || '').slice(0, 300);
    const statusMap = { approve: 'approved', reject: 'rejected', block: 'blocked' };
    const ref = db.collection('dating_profiles').doc(userId);
    const snap = await ref.get();
    if (!snap.exists) {
      throw new functions.https.HttpsError('not-found', 'Profil topilmadi');
    }
    await ref.set({
      status: statusMap[action],
      rejectionReason: action === 'approve' ? '' : reason,
      moderatedBy: adminUid,
      moderatedAt: admin.firestore.FieldValue.serverTimestamp(),
      ...(action === 'block' ? { active: false } : {}),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
    return { ok: true, status: statusMap[action] };
  });

/** Admin: tanishuv profillarini avtomatik tasdiqlash rejimi. */
exports.adminSetDatingAutoApprove = functions.https.onCall(async (data, context) => {
  const actor = await assertAdmin(String(data.adminPhone || ''), context);
  const enabled = data.enabled === true;
  // Yagona yozuvchi (moderation_modes.js): `settings/app.datingAutoApprove` + admin_audit; bir xil qiymat — noop.
  const out = await moderationModes.setModerationModeTx(db, admin, {
    mode: 'dating', enabled, actor, source: 'adminSetDatingAutoApprove',
  });
  return { ok: true, enabled, changed: out.changed };
});

/** Admin: Onlayn BOZOR эълонларини авто фаоллаштириш. */
exports.adminSetMarketAutoApprove = functions.https.onCall(async (data, context) => {
  const actor = await assertAdmin(String(data.adminPhone || ''), context);
  const enabled = data.enabled === true;
  // Yagona yozuvchi (moderation_modes.js): `settings/app.marketAutoApprove` + admin_audit; bir xil qiymat — noop.
  const out = await moderationModes.setModerationModeTx(db, admin, {
    mode: 'market', enabled, actor, source: 'adminSetMarketAutoApprove',
  });
  return { ok: true, enabled, changed: out.changed };
});

/** Admin: ИШ ЭЪЛОН — авто / қўлда тасдиқлаш. */
exports.adminSetJobsAutoApprove = functions.https.onCall(async (data, context) => {
  const actor = await assertAdmin(String(data.adminPhone || ''), context);
  const enabled = data.enabled === true;
  // Yagona yozuvchi (moderation_modes.js): `settings/app.jobsAutoApprove` + admin_audit; bir xil qiymat — noop.
  const out = await moderationModes.setModerationModeTx(db, admin, {
    mode: 'jobs', enabled, actor, source: 'adminSetJobsAutoApprove',
  });
  return { ok: true, enabled, changed: out.changed };
});

/** Admin: «Тавсия этамиз» витринаси — АВТО (барча фаол) / ҚЎЛДА (featuredOnHome). */
exports.adminSetPlatformFeaturedAuto = functions.https.onCall(async (data, context) => {
  await assertAdmin(String(data.adminPhone || ''), context);
  const enabled = data.enabled === true;
  await db.collection('settings').doc('app').set({
    platformFeaturedAuto: enabled,
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  }, { merge: true });
  return { ok: true, enabled };
});

/** AVA дўкони етказиб бериш ҳақи % — `settings/app.platformDeliveryFeePercent`. */
exports.adminSetPlatformDeliveryFeePercent = functions.https.onCall(async (data, context) => {
  const adminUid = await assertAdmin(String(data.adminPhone || ''), context);
  let pct = Number(data.percent);
  if (!Number.isFinite(pct) || pct < 0 || pct > 100) {
    throw new functions.https.HttpsError(
        'invalid-argument', 'percent 0..100 бўлиши керак');
  }
  pct = Math.round(pct * 100) / 100;
  // 9/41-қоида: ҳар ўзгариш версияланади ва тарихга (immutable) ёзилади —
  // буюртма `deliveryFeeVersion` орқали қайси % билан ҳисобланганини билади.
  // Версия йўқ эски созлама — 0 (биринчи ўзгариш → v1).
  const appRef = db.collection('settings').doc('app');
  const version = await db.runTransaction(async (t) => {
    const snap = await t.get(appRef);
    const cur = snap.exists ? (snap.data() || {}) : {};
    const prevVerRaw = Number(cur.platformDeliveryFeeVersion);
    const prevVer = Number.isInteger(prevVerRaw) && prevVerRaw > 0 ? prevVerRaw : 0;
    const prevPctRaw = cur.platformDeliveryFeePercent;
    const prevPercent = (typeof prevPctRaw === 'number' && Number.isFinite(prevPctRaw))
      ? prevPctRaw
      : null;
    const next = prevVer + 1;
    t.set(appRef, {
      platformDeliveryFeePercent: pct,
      platformDeliveryFeeVersion: next,
      // `updatedBy` (админ телефони) БУ ЕРГА ЁЗИЛМАЙДИ: `settings/app` ҳаммага
      // очиқ ўқилади (40-қоида, PII). Ким ўзгартирди — ёпиқ тарих ҳужжатида (`by`).
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
    t.create(db.collection('platform_delivery_fee_history').doc(`v${next}`), {
      percent: pct,
      prevPercent,
      version: next,
      by: adminUid,
      at: admin.firestore.FieldValue.serverTimestamp(),
    });
    return next;
  });
  console.log(JSON.stringify({
    action: 'adminSetPlatformDeliveryFeePercent', result: 'ok', userId: adminUid,
    percent: pct, version,
  }));
  return { ok: true, percent: pct, version };
});

// ══════════════════════════════════════
// GLOBAL SEARCH INDEX (`search_index`)
// ══════════════════════════════════════

function searchIndexDocId(type, sourceId) {
  const sid = String(sourceId || '').trim().replace(/[/\\]/g, '_');
  return `${type}_${sid}`.slice(0, 700);
}


async function upsertSearchIndexEntry(entry) {
  const type = String(entry.type || '').trim();
  const sourceId = String(entry.sourceId || '').trim();
  if (!type || !sourceId) return;
  const id = searchIndexDocId(type, sourceId);
  const keywords = Array.isArray(entry.keywords)
    ? entry.keywords.map((k) => String(k || '').trim().toLowerCase()).filter(Boolean).slice(0, 48)
    : [];
  const tokens = Array.isArray(entry.searchTokens) && entry.searchTokens.length
    ? entry.searchTokens.slice(0, SEARCH_INDEX_MAX_TOKENS)
    : buildSearchIndexTokens(
      entry.title, entry.subtitle, ...(keywords),
      entry.geo && entry.geo.from, entry.geo && entry.geo.to,
    );
  const payload = {
    type,
    moduleId: String(entry.moduleId || '').trim(),
    sourceCollection: String(entry.sourceCollection || '').trim(),
    sourceId,
    title: String(entry.title || '').trim().slice(0, 160),
    subtitle: String(entry.subtitle || '').trim().slice(0, 200),
    imageUrl: String(entry.imageUrl || '').trim(),
    iconKey: String(entry.iconKey || '').trim(),
    keywords,
    searchTokens: tokens,
    priorityBoost: Math.trunc(Number(entry.priorityBoost) || 0),
    active: entry.active !== false,
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  };
  if (entry.price != null && Number.isFinite(Number(entry.price))) {
    payload.price = Math.trunc(Number(entry.price));
  } else {
    payload.price = admin.firestore.FieldValue.delete();
  }
  if (entry.geo && typeof entry.geo === 'object') {
    const geo = {};
    if (entry.geo.from) geo.from = String(entry.geo.from).trim();
    if (entry.geo.to) geo.to = String(entry.geo.to).trim();
    if (entry.geo.districtId) geo.districtId = String(entry.geo.districtId).trim();
    if (Object.keys(geo).length) payload.geo = geo;
  }
  // Онлайн дўкон (2026-10-25): натижа босилганда АЙНАН қайси дўкон/йўналиш очилиши (`shop_search_index.js`).
  if (entry.target && typeof entry.target === 'object') {
    payload.target = {
      ownerPhone: String(entry.target.ownerPhone || '').replace(/\D/g, '').slice(0, 15),
      businessId: String(entry.target.businessId || '').trim().slice(0, 128),
    };
  }
  await db.collection('search_index').doc(id).set(payload, { merge: true });
}

async function deleteSearchIndexEntry(type, sourceId) {
  const id = searchIndexDocId(type, sourceId);
  await db.collection('search_index').doc(id).delete().catch(() => null);
}

function platformProductToSearchEntry(id, d) {
  const name = String(d.name || '').trim();
  const active = d.active !== false && name.length > 0;
  const urls = Array.isArray(d.imageUrls) ? d.imageUrls : [];
  const cover = String((urls[0] || d.imageUrl || '')).trim();
  const kind = String(d.goodsKind || '').trim();
  // 2026-10-07: «AVA дўкони» йўқ — AVA товари Улгуржи бозорда. «дўкон»
  // калити қолди: одатланган одам шу сўз билан ҳам топсин.
  const keywords = ['ава', 'ava', 'улгуржи', 'ulgurji', 'оптом', 'optom', 'дўкон', 'дукон'];
  if (kind === 'food') keywords.push('озиқ', 'oziq', 'food');
  if (kind === 'non_food') keywords.push('но-озиқ', 'non_food');
  return {
    type: 'platform_product',
    moduleId: 'platform',
    sourceCollection: 'platform_products',
    sourceId: id,
    title: name,
    subtitle: 'Улгуржи бозор · AVA',
    price: Math.trunc(Number(d.price) || 0),
    imageUrl: cover,
    iconKey: 'shop',
    keywords,
    priorityBoost: 0,
    active,
  };
}

function adToSearchEntry(id, d) {
  const adType = String(d.type || '').trim();
  const isMarket = adType === 'cheap_product';
  const isJob = ['work', 'service', 'ad'].includes(adType);
  if (!isMarket && !isJob) return null;
  const title = String(d.title || '').trim()
    || String(d.text || '').trim().slice(0, 80);
  const status = String(d.status || '');
  const active = status === 'active' && title.length > 0;
  const desc = String(d.description || d.text || '');
  const tokens = Array.isArray(d.searchTokens) && d.searchTokens.length
    ? d.searchTokens
    : buildSearchIndexTokens(title, desc);
  if (isMarket) {
    return {
      type: 'market_ad',
      moduleId: 'cheap_products_home',
      sourceCollection: 'ads',
      sourceId: id,
      title,
      subtitle: 'Онлайн бозор',
      price: Math.trunc(Number(d.price) || 0),
      imageUrl: Array.isArray(d.imageUrls) && d.imageUrls[0]
        ? String(d.imageUrls[0])
        : '',
      iconKey: 'shop',
      keywords: ['бозор', 'bozor', 'эълон', 'сотиш'],
      searchTokens: tokens,
      priorityBoost: 0,
      active,
    };
  }
  return {
    type: 'job',
    moduleId: 'jobs',
    sourceCollection: 'ads',
    sourceId: id,
    title,
    subtitle: 'ИШ ЭЪЛОН',
    imageUrl: '',
    iconKey: 'job',
    keywords: ['иш', 'ish', 'вакансия', 'эълон', adType],
    searchTokens: tokens,
    priorityBoost: 0,
    active,
  };
}

function breadImageUrl(d) {
  return String(
    d.imageUrl || d.imageURL || d.image_url || d.photoUrl || d.image || '',
  ).trim();
}

function breadProductToSearchEntry(id, d) {
  const name = String(d.name || '').trim();
  const typeRaw = String(d.type || '').trim();
  const keywords = ['нон', 'non', 'патир', 'чўрек', typeRaw];
  return {
    type: 'bread_product',
    moduleId: 'bread',
    sourceCollection: 'bread_products',
    sourceId: id,
    title: name,
    subtitle: 'Нон',
    price: Math.trunc(Number(d.price) || 0),
    imageUrl: breadImageUrl(d),
    iconKey: 'bread',
    keywords,
    priorityBoost: 4,
    active: name.length > 0,
  };
}

// yukListingToSearchEntry → functions/yuk_intercity.js (yukIntercity.listingToSearchEntry)

const {onDocumentWritten} = require('firebase-functions/v2/firestore');

exports.onSearchIndexPlatformProductWrite = onDocumentWritten(
  fnCaps.triggerV2({
    document: 'platform_products/{id}',
    region: 'europe-west1',
  }),
  async (event) => {
    const id = event.params.id;
    const after = event.data && event.data.after;
    if (!after || !after.exists) {
      await deleteSearchIndexEntry('platform_product', id);
      return;
    }
    const d = after.data() || {};
    // ── w3-extras: СМ таклифи индексланмайди (эга 2026-12-15 «розиман») ──
    if (await dropSmOfferSearchEntry(id, d)) return;
    await upsertSearchIndexEntry(platformProductToSearchEntry(id, d));
  },
);

/**
 * «AVA Супермаркет» таклифи (`smGroupId` бор — `sm_catalog_version.isSmDoc`, илова сўрови `smGroupId > ''` билан
 * бир хил) глобал `search_index`га ТУШМАЙДИ (эга 2026-12-15 «розиман»): бош қидирув СМ гуруҳларини каталогдан
 * ўзи кўрсатади (илова, 2-тўлқин) — индекс ёзуви иккинчи нусха бўлиб, Улгуржи экранига (сотиб бўлмайдиган йўл,
 * `placeOrderPostPaid` → SUPERMARKET_PRODUCT_USE_SUPERMARKET) ва устамасиз нархга олиб борарди. `search_index`нинг
 * бошқа ўқувчиси йўқ (сервер фақат ёзади; илова: бош қидирув + `searchShops` фақат `shop` тури) — шунинг учун
 * белгилаш эмас, ўтказиб юбориш. Эски ёзув бўлса — ўчирилади (1 ўқиш; ёзиш фақат бор бўлса). Қолганлари:
 * `tools/cleanup_sm_search_index.js`. → true: СМ таклифи (чақирувчи индексламайди).
 */
async function dropSmOfferSearchEntry(id, d) {
  if (!require('./sm_catalog_version').isSmDoc(d)) return false;
  const ref = db.collection('search_index').doc(searchIndexDocId('platform_product', id));
  if ((await ref.get()).exists) {
    await ref.delete();
    console.log(JSON.stringify({ action: 'onSearchIndexPlatformProductWrite', productId: id, result: 'sm_offer_entry_removed' }));
  }
  return true;
}
// ── /w3-extras ──

exports.onSearchIndexAdWrite = onDocumentWritten(
  fnCaps.triggerV2({
    document: 'ads/{adId}',
    region: 'europe-west1',
  }),
  async (event) => {
    const id = event.params.adId;
    const after = event.data && event.data.after;
    if (!after || !after.exists) {
      await deleteSearchIndexEntry('market_ad', id);
      await deleteSearchIndexEntry('job', id);
      return;
    }
    const d = after.data() || {};
    const entry = adToSearchEntry(id, d);
    if (!entry) return;
    if (entry.type === 'market_ad') {
      await deleteSearchIndexEntry('job', id);
    } else {
      await deleteSearchIndexEntry('market_ad', id);
    }
    await upsertSearchIndexEntry(entry);
  },
);

exports.onSearchIndexBreadProductWrite = onDocumentWritten(
  fnCaps.triggerV2({
    document: 'bread_products/{id}',
    region: 'europe-west1',
  }),
  async (event) => {
    const id = event.params.id;
    const after = event.data && event.data.after;
    if (!after || !after.exists) {
      await deleteSearchIndexEntry('bread_product', id);
      return;
    }
    await upsertSearchIndexEntry(
      breadProductToSearchEntry(id, after.data() || {}),
    );
  },
);

// Онлайн дўкон: маҳсулот (`tv_shop_items`), онлайн дўкон (`tv_shops`), йўналиш (`businesses`) → search_index
// (2026-10-25, 4-босқич; functions/shop_search_index.js).
require('./shop_search_index').attachShopSearchIndex(exports, {
  db, onDocumentWritten, upsertSearchIndexEntry, deleteSearchIndexEntry,
  ownerUidSvc, // `shop_*` ёзувида `target.ownerUid` (махфийлик 2-қисм, эга 2026-12-15)
});

// onSearchIndexYukListingWrite — yuk_listings/{id} → search_index (yuk_intercity.js)
yukIntercity.attachSearchIndex(exports, {
  upsertSearchIndexEntry,
  deleteSearchIndexEntry,
});

const SEARCH_SERVICE_SEEDS = [
  {
    id: 'local_taxi',
    moduleId: 'local_taxi',
    title: 'Маҳаллий такси',
    subtitle: 'Туман ичида такси',
    iconKey: 'taxi',
    keywords: ['такси', 'taxi', 'маҳаллий', 'махаллий', 'йўловчи'],
    boost: 22,
  },
  {
    id: 'intercity',
    moduleId: 'intercity',
    title: 'Шаҳарлараро такси',
    subtitle: 'Шаҳарлараро йўналиш',
    iconKey: 'taxi',
    keywords: ['такси', 'taxi', 'шаҳарлараро', 'тошкент', 'йўловчи'],
    boost: 24,
  },
  {
    id: 'marshrut',
    moduleId: 'marshrut',
    title: 'Маршрут такси',
    subtitle: 'Маршрут бўйича',
    iconKey: 'taxi',
    keywords: ['такси', 'taxi', 'маршрут', 'marshrut'],
    boost: 20,
  },
  {
    id: 'yuk_local',
    moduleId: 'yuk_local',
    title: 'Туман ичида юк',
    subtitle: 'Яқин юк машиналари',
    iconKey: 'yuk',
    keywords: ['юк', 'yuk', 'груз', 'туман', 'яқин', 'машина', 'такси'],
    boost: 18,
  },
  {
    id: 'yuk_intercity',
    moduleId: 'yuk_intercity',
    title: 'Шаҳарлараро юк',
    subtitle: 'Юк биржаси эълонлари',
    iconKey: 'yuk',
    keywords: ['юк', 'yuk', 'биржа', 'груз', 'шаҳарлараро', 'такси'],
    boost: 18,
  },
  {
    id: 'platform',
    moduleId: 'platform',
    // `moduleId: 'platform'` АТАЙЛАБ ўзгармади: Play'даги эски илова уни
    // эски дўкон экранига, янгиси — Улгуржи бозорга очади (2026-10-07).
    title: 'Улгуржи бозор',
    subtitle: 'AVA ва сотувчилар товарлари',
    iconKey: 'shop',
    keywords: ['улгуржи', 'ulgurji', 'оптом', 'optom', 'ава', 'ava', 'дўкон', 'дукон', 'магазин'],
    boost: 20,
  },
  {
    id: 'bread',
    moduleId: 'bread',
    title: 'Нон',
    subtitle: 'Нон буюртма',
    iconKey: 'bread',
    keywords: ['нон', 'non', 'патир', 'чўрек'],
    boost: 20,
  },
  {
    id: 'jobs',
    moduleId: 'jobs',
    title: 'ИШ ЭЪЛОН',
    subtitle: 'Иш ва хизмат эълонлари',
    iconKey: 'job',
    keywords: ['иш', 'ish', 'вакансия', 'эълон', 'лаборант'],
    boost: 22,
  },
  {
    id: 'cheap_products_home',
    moduleId: 'cheap_products_home',
    title: 'Онлайн бозор',
    subtitle: 'Арзон маҳсулотлар',
    iconKey: 'shop',
    keywords: ['бозор', 'bozor', 'сотиш', 'магазин'],
    boost: 18,
  },
  {
    id: 'milk',
    moduleId: 'milk',
    title: 'Сут қабул',
    subtitle: 'Сут ва қишлоқ маҳсулотлари',
    iconKey: 'milk',
    keywords: ['сут', 'sut', 'қатиқ', 'тухум'],
    boost: 16,
  },
  {
    id: 'oil_change',
    moduleId: 'oil_change',
    title: 'Мой алмаштириш',
    subtitle: 'Авто сервис',
    iconKey: 'oil',
    keywords: ['мой', 'oil', 'авто', 'машина'],
    boost: 14,
  },
  {
    id: 'sell',
    moduleId: 'sell',
    title: 'Сотиш',
    subtitle: 'Сотиш маркази',
    iconKey: 'sell',
    keywords: ['сотиш', 'sotish', 'продаж'],
    boost: 14,
  },
  {
    id: 'carpet_wash',
    moduleId: 'carpet_wash',
    title: 'Гилам ювиш',
    subtitle: 'Гилам хизмати',
    iconKey: 'carpet',
    keywords: ['гилам', 'gilam', 'ювиш'],
    boost: 12,
  },
];

const SEARCH_ROUTE_HUBS = ['Гурлан', 'Урганч', 'Хива'];
const SEARCH_ROUTE_DESTS = [
  'Тошкент', 'Самарқанд', 'Бухоро', 'Навоий', 'Нукус',
  'Андижон', 'Фарғона', 'Қарши', 'Термиз', 'Урганч', 'Хива',
];

/** Гурлан МФЙ — маҳаллий такси қидирув (P1 local_place). */
const SEARCH_GURLAN_MFY = [
  'Ёрмиш МФЙ', 'Обод МФЙ', 'Ишонч МФЙ', 'Дўстлик МФЙ', 'Навбаҳор МФЙ',
  'Чинобод МФЙ', 'Боғишамол МФЙ', 'Марифат МФЙ', 'Мевазор МФЙ', 'Дўсимбий МФЙ',
  'Фидокор МФЙ', 'Навбир-ёп МФЙ', 'Нукус МФЙ', 'Нурафшон МФЙ', 'Қатариқ МФЙ',
  'Чаккалар МФЙ', 'Зиёкор МФЙ', 'Сахтиён МФЙ', 'Янги боғ МФЙ', 'Эсабий МФЙ',
  'Қангли МФЙ', 'Ватанпарвар МФЙ', 'Марбугат МФЙ', 'Бирлашган МФЙ', 'Гулшан МФЙ',
  'Бўзқалъа МФЙ', 'Олчин МФЙ', 'Ўйилма МФЙ', 'Деҳқонобод МФЙ', 'Тахтакўпир МФЙ',
  'Мойли МФЙ', 'Шанғи МФЙ', 'Олға МФЙ', 'Янги аср МФЙ', 'Болдоқли МФЙ',
  'Шодлик МФЙ', 'Эшимжирон МФЙ', 'Жалойир МФЙ', 'Пахтачи МФЙ', 'Нурли йўл МФЙ',
  'Совунчи МФЙ', 'Пахтакор МФЙ', 'Деҳқон МФЙ', 'Беш уй МФЙ', 'Боғистон МФЙ',
  'Оққум МФЙ', 'Нуробод МФЙ', 'Дўстлик боғи МФЙ',
];

/** Admin: хизмат + йўналиш seed + мавжуд товар/эълон backfill. */
exports.adminSeedSearchIndex = functions
  .runWith({ timeoutSeconds: 540, memory: '1GB' })
  .https.onCall(async (data, context) => {
    await assertAdmin(String(data.adminPhone || ''), context);
    let services = 0;
    let routes = 0;
    let products = 0;
    let ads = 0;
    let bread = 0;
    let yuk = 0;
    let places = 0;

    for (const s of SEARCH_SERVICE_SEEDS) {
      await upsertSearchIndexEntry({
        type: 'service',
        moduleId: s.moduleId,
        sourceCollection: 'seed',
        sourceId: s.id,
        title: s.title,
        subtitle: s.subtitle,
        iconKey: s.iconKey,
        keywords: s.keywords,
        priorityBoost: s.boost,
        active: true,
      });
      services += 1;
    }
    // Eski yagona "Yuk birja" xizmat kartasi — endi yuk_local + yuk_intercity.
    await deleteSearchIndexEntry('service', 'yuk_birja');
    // «Овқат» модули олиб ташланди (2026-10-11) — хизмат картаси ҳам.
    await deleteSearchIndexEntry('service', 'food');

    for (const from of SEARCH_ROUTE_HUBS) {
      for (const to of SEARCH_ROUTE_DESTS) {
        if (from === to) continue;
        const sid = `${from}_${to}`.replace(/\s+/g, '_');
        await upsertSearchIndexEntry({
          type: 'intercity_route',
          moduleId: 'intercity',
          sourceCollection: 'seed',
          sourceId: sid,
          title: `${from} → ${to}`,
          subtitle: 'Шаҳарлараро такси',
          iconKey: 'taxi',
          keywords: [
            'такси', 'taxi', 'шаҳарлараро', from, to,
            `${to}га`, 'йўловчи',
          ],
          geo: { from, to },
          priorityBoost: 10,
          active: true,
        });
        routes += 1;
      }
    }

    for (const mfy of SEARCH_GURLAN_MFY) {
      const sid = mfy.replace(/\s+/g, '_');
      await upsertSearchIndexEntry({
        type: 'local_place',
        moduleId: 'local_taxi',
        sourceCollection: 'seed_mfy',
        sourceId: sid,
        title: mfy,
        subtitle: 'Гурлан · маҳаллий такси',
        iconKey: 'taxi',
        keywords: [
          'такси', 'taxi', 'мфй', 'mfy', 'маҳалла', 'гурлан', 'gurlan', mfy,
        ],
        geo: { districtId: 'gurlan', from: mfy },
        priorityBoost: 8,
        active: true,
      });
      places += 1;
    }

    const prodSnap = await db.collection('platform_products').limit(2000).get();
    for (const doc of prodSnap.docs) {
      // w3-extras (эга 2026-12-15 «розиман»): СМ таклифи индексга қайта тушмасин.
      if (await dropSmOfferSearchEntry(doc.id, doc.data() || {})) continue;
      await upsertSearchIndexEntry(platformProductToSearchEntry(doc.id, doc.data() || {}));
      products += 1;
    }

    const adsSnap = await db.collection('ads').limit(2000).get();
    for (const doc of adsSnap.docs) {
      const entry = adToSearchEntry(doc.id, doc.data() || {});
      if (!entry) continue;
      await upsertSearchIndexEntry(entry);
      ads += 1;
    }

    const breadSnap = await db.collection('bread_products').limit(500).get();
    for (const doc of breadSnap.docs) {
      await upsertSearchIndexEntry(
        breadProductToSearchEntry(doc.id, doc.data() || {}),
      );
      bread += 1;
    }

    const yukSnap = await db.collection('yuk_listings').limit(500).get();
    for (const doc of yukSnap.docs) {
      await upsertSearchIndexEntry(
        yukIntercity.listingToSearchEntry(doc.id, doc.data() || {}),
      );
      yuk += 1;
    }

    return {
      ok: true,
      services,
      routes,
      places,
      products,
      ads,
      bread,
      yuk,
    };
  });

/** Qiziqish bildirish — o'zaro (mutual) bo'lsa avtomatik match. */
exports.sendDatingInterest = functions.https.onCall(async (data, context) => {
  const fromId = datingCallerUid(context);
  const toId = canonicalUid(String(data.toUserId || ''));
  if (!toId || toId === fromId) {
    throw new functions.https.HttpsError('invalid-argument', 'bad target');
  }

  const [meSnap, toSnap] = await Promise.all([
    db.collection('dating_profiles').doc(fromId).get(),
    db.collection('dating_profiles').doc(toId).get(),
  ]);
  if (!meSnap.exists || meSnap.data().status !== 'approved') {
    throw new functions.https.HttpsError(
      'failed-precondition', 'Profilingiz tasdiqlanmagan');
  }
  if (!toSnap.exists || toSnap.data().status !== 'approved' ||
      toSnap.data().active === false) {
    throw new functions.https.HttpsError(
      'failed-precondition', 'Profil mavjud emas');
  }
  if (meSnap.data().gender === toSnap.data().gender) {
    throw new functions.https.HttpsError('failed-precondition', 'Mos kelmaydi');
  }

  const [b1, b2] = await Promise.all([
    db.collection('dating_blocks').doc(fromId).collection('list').doc(toId).get(),
    db.collection('dating_blocks').doc(toId).collection('list').doc(fromId).get(),
  ]);
  if (b1.exists || b2.exists) {
    throw new functions.https.HttpsError('permission-denied', 'Bloklangan');
  }

  const mId = datingMatchId(fromId, toId);
  const matchRef = db.collection('dating_matches').doc(mId);
  const matchSnap = await matchRef.get();
  if (matchSnap.exists) {
    return { ok: true, matched: true, matchId: mId };
  }

  const myName = String(meSnap.data().displayName || '');
  const toName = String(toSnap.data().displayName || '');

  // Teskari yo'nalishda pending interest bormi? → avto-match.
  const reverseQ = await db.collection('dating_interests')
    .where('fromId', '==', toId)
    .where('toId', '==', fromId)
    .where('status', '==', 'pending')
    .limit(1).get();
  if (!reverseQ.empty) {
    const batch = db.batch();
    batch.update(reverseQ.docs[0].ref, {
      status: 'accepted',
      respondedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    batch.set(matchRef, {
      users: [fromId, toId],
      userNames: { [fromId]: myName, [toId]: toName },
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      lastMessage: '',
      lastMessageAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    await batch.commit();
    return { ok: true, matched: true, matchId: mId };
  }

  const dupQ = await db.collection('dating_interests')
    .where('fromId', '==', fromId)
    .where('toId', '==', toId)
    .where('status', '==', 'pending')
    .limit(1).get();
  if (!dupQ.empty) {
    return { ok: true, matched: false, alreadySent: true };
  }

  await db.collection('dating_interests').add({
    fromId, toId,
    fromName: myName,
    toName,
    status: 'pending',
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  return { ok: true, matched: false };
});

/** Qiziqishga javob (qabul/rad). Qabul → match yaratiladi. */
exports.respondDatingInterest = functions.https.onCall(async (data, context) => {
  const uid = datingCallerUid(context);
  const interestId = String(data.interestId || '');
  const accept = data.accept === true;
  if (!interestId) {
    throw new functions.https.HttpsError('invalid-argument', 'interestId required');
  }
  const ref = db.collection('dating_interests').doc(interestId);
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) {
      throw new functions.https.HttpsError('not-found', 'Topilmadi');
    }
    const d = snap.data();
    if (d.toId !== uid) {
      throw new functions.https.HttpsError('permission-denied', 'Sizniki emas');
    }
    if (d.status !== 'pending') {
      return { ok: true, status: d.status };
    }
    if (!accept) {
      tx.update(ref, {
        status: 'declined',
        respondedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      return { ok: true, status: 'declined' };
    }
    const mId = datingMatchId(d.fromId, d.toId);
    const matchRef = db.collection('dating_matches').doc(mId);
    tx.update(ref, {
      status: 'accepted',
      respondedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    tx.set(matchRef, {
      users: [d.fromId, d.toId],
      userNames: { [d.fromId]: d.fromName || '', [d.toId]: d.toName || '' },
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      lastMessage: '',
      lastMessageAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    return { ok: true, status: 'accepted', matchId: mId };
  });
});

// ═══════════════════════════════════════════════════════════════════════════
// NASAB DARAXTI — global graf poydevori (Faza 1: migratsiya + komponent)
// ═══════════════════════════════════════════════════════════════════════════

// ── Qarindoshlar: telefon bo'yicha kuzatuv + ro'yxatdan o'tish xabarlari ──

function isUserProfileReady(data) {
  if (!data) return false;
  const name = String(data.name || data.fullName || '').trim();
  return name.length >= 2;
}

function relativeJoinAlertDocId(alertType, targetPhone) {
  return alertType === 'new_user_welcome' ? '_welcome' : canonicalUid(targetPhone);
}

async function hasRelativeJoinAlert(ownerUid, targetPhone, alertType) {
  const id = relativeJoinAlertDocId(alertType, targetPhone);
  const snap = await db.collection('users').doc(ownerUid)
    .collection('relative_join_alerts').doc(id).get();
  return snap.exists;
}

async function markRelativeJoinAlert(ownerUid, targetPhone, alertType, extra = {}) {
  const id = relativeJoinAlertDocId(alertType, targetPhone);
  await db.collection('users').doc(ownerUid)
    .collection('relative_join_alerts').doc(id).set({
      ...extra,
      type: alertType,
      targetPhone: canonicalUid(targetPhone),
      notifiedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
}

async function upsertRelativePhoneWatcher(ownerUid, personId, displayName, phone) {
  const p = canonicalUid(phone);
  if (!p || p.length < 12 || p === ownerUid) return;
  const entryId = `${ownerUid}_${personId}`;
  await db.collection('relative_phone_watchers').doc(p)
    .collection('entries').doc(entryId).set({
      ownerUid,
      personId,
      displayName: String(displayName || '').trim() || 'Қариндош',
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
}

async function removeRelativePhoneWatcher(ownerUid, personId, phone) {
  const p = canonicalUid(phone);
  if (!p || p.length < 12) return;
  const entryId = `${ownerUid}_${personId}`;
  try {
    await db.collection('relative_phone_watchers').doc(p)
      .collection('entries').doc(entryId).delete();
  } catch (_) { /* noop */ }
}

async function notifyOwnerRelativeJoined(ownerUid, displayName, phone, personId = '') {
  if (await hasRelativeJoinAlert(ownerUid, phone, 'owner_notified')) return false;
  const name = String(displayName || 'Қариндош').trim() || 'Қариндош';
  await notifyUserInApp({
    userId: ownerUid,
    title: '👨‍👩‍👧 Қариндош иловада',
    body: `Қариндошингиз ${name} AVA иловасига қўшилди.`,
    category: 'info',
    source: 'relative_registered',
    dataType: 'relative_registered',
    screen: 'relatives',
    extraData: {
      personId: personId || '',
      registeredPhone: canonicalUid(phone),
    },
  });
  await markRelativeJoinAlert(ownerUid, phone, 'owner_notified', {
    personId,
    displayName: name,
  });
  return true;
}

async function notifyNewUserRelativesWaiting(newUid) {
  if (await hasRelativeJoinAlert(newUid, newUid, 'new_user_welcome')) return false;
  await notifyUserInApp({
    userId: newUid,
    title: '👨‍👩‍👧 Қариндошлар кутмоқда',
    body: 'Сизни Қариндошларингиз кутмоқда. Қариндошлар тугмаси орқали Насаб дарахтига уланинг.',
    category: 'info',
    source: 'relative_waiting',
    dataType: 'relative_waiting',
    screen: 'relatives',
  });
  await markRelativeJoinAlert(newUid, newUid, 'new_user_welcome');
  return true;
}

async function notifyWatchersForRegisteredUser(newUid, userData) {
  const phone = canonicalUid(userData.phone || userData.phoneDigits || newUid);
  if (!phone || phone.length < 12) return { watchers: 0, notified: 0 };

  const entriesSnap = await db.collection('relative_phone_watchers').doc(phone)
    .collection('entries').get();
  if (entriesSnap.empty) return { watchers: 0, notified: 0 };

  let notified = 0;
  for (const doc of entriesSnap.docs) {
    const row = doc.data() || {};
    const ownerUid = row.ownerUid;
    if (!ownerUid || ownerUid === newUid) continue;
    const name = String(row.displayName || 'Қариндош').trim() || 'Қариндош';
    const sent = await notifyOwnerRelativeJoined(
      ownerUid, name, phone, row.personId || '');
    if (sent) notified++;
  }

  await notifyNewUserRelativesWaiting(newUid);
  return { watchers: entriesSnap.size, notified };
}

/// [peopleDocs] — `relatives/{ownerUid}/people` ҳужжатлари (ensureMyTree бир марта ўқийди, эга 2026-12-15).
async function backfillRelativePhoneWatchers(ownerUid, peopleDocs) {
  for (const doc of peopleDocs) {
    const data = doc.data() || {};
    const phone = canonicalUid(data.phone || '');
    if (phone.length >= 12 && phone !== ownerUid) {
      await upsertRelativePhoneWatcher(
        ownerUid,
        doc.id,
        String(data.fullName || '').trim() || 'Қариндош',
        phone);
    }
  }
}

/// [peopleDocs] — `relatives/{ownerUid}/people` ҳужжатлари (ensureMyTree бир марта ўқийди).
/// Ўқиш тартиби ва тўплами аввалгидек (аввал огоҳлантириш, йўқ бўлсагина `users`), фақат ҳар қадам БИТТА
/// `getAll` (аввал ҳар қариндошга кетма-кет 2 та get; эга 2026-12-15). Хабар юбориш тартиби — рўйхат тартибида;
/// `notifyOwnerRelativeJoined` огоҳлантиришни ўзи қайта текширади (бир телефонли икки қариндош — бир хабар).
async function checkOwnerRegisteredRelatives(ownerUid, peopleDocs) {
  const rows = [];
  for (const doc of peopleDocs) {
    const data = doc.data() || {};
    const phone = canonicalUid(data.phone || '');
    if (!phone || phone.length < 12 || phone === ownerUid) continue;
    const alertRef = db.collection('users').doc(ownerUid).collection('relative_join_alerts')
      .doc(relativeJoinAlertDocId('owner_notified', phone));
    rows.push({ doc, data, phone, alertRef, userRef: db.collection('users').doc(phone) });
  }
  if (!rows.length) return { notified: 0 };
  const alerts = await getDocsByPath(rows.map((r) => r.alertRef));
  const open = rows.filter((r) => !alerts.get(r.alertRef.path).exists);
  if (!open.length) return { notified: 0 };
  const regs = await getDocsByPath(open.map((r) => r.userRef));
  let notified = 0;
  for (const r of open) {
    const regSnap = regs.get(r.userRef.path);
    if (!regSnap.exists || !isUserProfileReady(regSnap.data())) continue;
    const displayName = String(r.data.fullName || '').trim() || 'Қариндош';
    const sent = await notifyOwnerRelativeJoined(
      ownerUid, displayName, r.phone, r.doc.id);
    if (sent) notified++;
  }
  return { notified };
}

async function syncRelativePhoneWatcherFromWrite(change, uid, pid, data) {
  const beforeData = change.before.exists ? (change.before.data() || {}) : {};
  const oldPhone = canonicalUid(beforeData.phone || '');
  const newPhone = canonicalUid((data || {}).phone || '');
  const displayName = String((data || {}).fullName || '').trim() || 'Қариндош';

  if (!change.after.exists) {
    if (oldPhone.length >= 12) {
      await removeRelativePhoneWatcher(uid, pid, oldPhone);
    }
    return;
  }

  if (oldPhone.length >= 12 && oldPhone !== newPhone) {
    await removeRelativePhoneWatcher(uid, pid, oldPhone);
  }

  if (newPhone.length >= 12 && newPhone !== uid) {
    await upsertRelativePhoneWatcher(uid, pid, displayName, newPhone);
    const regSnap = await db.collection('users').doc(newPhone).get();
    if (regSnap.exists && isUserProfileReady(regSnap.data())) {
      await notifyOwnerRelativeJoined(uid, displayName, newPhone, pid);
    }
  }
}

// Шажара ёрдамчилари (профил → «Мен» синхрони, S0 қулфлари, тарих, backfill, redirect/ҳаволалар,
// ensureTreeForUid) — `tree_core.js` (S1 refactor, хулқ ўзгармаган).

/// Illa kirishda: komponent + "Men" tuguni + mavjud qarindoshlarni migratsiya.
/// Idempotent — qayta chaqirsa zarar yo'q.
/// O'qishlar (ega 2026-12-15 «ҳа, албатта»; javob va yozuvlar avvalgidek): qarindoshlar ro'yxati BIR marta
/// (avval 3 marta), tugun/ogohlantirish/users — getAll bo'laklari, `users/{uid}` qayta o'qilmaydi; backfill
/// [TREE_BACKFILL_VERSION] belgisi bo'lsa o'tkaziladi (`migrated: 0`, `users` ga yozuv yo'q).
exports.ensureMyTree = functions.https.onCall(async (data, context) => {
  const started = Date.now();
  const uid = datingCallerUid(context);
  const userRef = db.collection('users').doc(uid);
  const userSnap = await userRef.get();
  const u = userSnap.data() || {};

  // "Men" tuguni — атомар, ягона жой (tree_core.ensureSelfNode; эга 2026-12-25: бир вақтдаги чақирувлар иккинчи «Мен»
  // яратарди). `treePersonId` бор бўлса аввалгидек: қўшимча ўқиш/ёзув йўқ. Янги тугунда `users.treePersonId` (ва йўқ бўлса
  // `treeComponentId`) транзакциянинг ўзида ёзилади — қуйидаги `updates`га кирмайди.
  const ens = await ensureSelfNode(uid, u);
  let componentId = ens.componentId;
  let selfId = ens.selfId;

  const updates = {};
  if (!ens.user.treeComponentId) updates.treeComponentId = componentId;

  await syncSelfRelativePerson(uid, selfId, ens.user, componentId);

  // S1 §10.3 (PROPOSED): узилиб қолган «Ҳа, бу менман» claim'и (`claiming`) — давом эттирилади (1 сўров; жавоб ўзгармайди).
  try {
    const pend = await db.collection('tree_link_invites').where('toUid', '==', uid).where('status', '==', 'claiming').limit(3).get();
    for (const inv of pend.docs) {
      if (((inv.data() || {}).claim || {}).uid !== uid) continue;
      const iv = inv.data() || {};
      const fl = iv.channel === 'familylinks';
      // allowStatuses: [] — фақат ДАВОМ (режа эскирган бўлса таклиф бошланғич ҳолатига қайтади; янги claim бу ерда
      // бошланмайди: телефон/таклиф юборувчи тасдиғи — respondTreeLinkInvite'да).
      const r = await treeCore.claimCore({ uid, invRef: inv.ref, action: 'ensureMyTree.resumeClaim', bonus: !fl, allowStatuses: [] });
      if (r.status === 'accepted') {
        componentId = r.componentId;
        selfId = r.personId;
        delete updates.treeComponentId; // claimCore ёзди (users.treeComponentId / treePersonId)
        delete updates.treePersonId;
        if (fl) {
          // Аудит F6: FamilyLinks жуфтлиги — бонус йўқ; жойлаштиришнинг қолган қадамлари (дубликат бирлаштириш, боғланиш).
          await treeCore.placeFamilyLinkInTree(String(iv.familyLinkPairKey || ''), { runId: 'resume',
            maxAbsorb: require('./tree_fl_place').TREE_FL_HOOK_MAX_ABSORB }).catch(() => null);
        } else {
          await treeBonusStep(inv.id).catch(() => null);
        }
      }
    }
  } catch (e) {
    console.warn(JSON.stringify({ module: 'tree', action: 'ensureMyTree.resumeClaim', result: 'error',
      errorCode: (e && e.details && e.details.code) || 'TREE_CLAIM_RESUME_FAILED', user: uid.slice(-4) }));
  }

  // Qarindoshlar ro'yxati — BIR marta («Мен» yozuvi sinxronidan keyin, avvalgidek).
  const peopleDocs =
    (await db.collection('relatives').doc(uid).collection('people').get()).docs;

  // Backfill: relatives/{uid}/people → tree_persons/{xuddi shu id} + telefon kuzatuvchilari — faqat
  // [TREE_BACKFILL_VERSION] belgisi yo'q bo'lsa (birinchi to'liq o'tishgacha).
  const needBackfill = !(Number(u.treeBackfillV) >= TREE_BACKFILL_VERSION);
  let migrated = 0;
  if (needBackfill) {
    migrated = await backfillTreePersons(uid, componentId, peopleDocs);
    updates.treeMigratedAt = admin.firestore.FieldValue.serverTimestamp();
  }
  if (Object.keys(updates).length) await userRef.set(updates, { merge: true });
  if (needBackfill) {
    await backfillRelativePhoneWatchers(uid, peopleDocs);
    // Belgi — ikkala backfill ham muvaffaqiyatli tugagach (xato bo'lsa keyingi chaqiruvda qayta to'liq).
    await userRef.set({ treeBackfillV: TREE_BACKFILL_VERSION }, { merge: true });
  }
  const relCheck = await checkOwnerRegisteredRelatives(uid, peopleDocs);

  console.log(JSON.stringify({
    module: 'tree', action: 'ensureMyTree', result: 'ok', user: uid.slice(-4), people: peopleDocs.length,
    backfill: needBackfill, migrated, notified: relCheck.notified, duration: Date.now() - started,
  }));
  return {
    ok: true,
    componentId,
    personId: selfId,
    migrated,
    relativesRegisteredNotified: relCheck.notified,
  };
});

/// relatives/people o'zgarsa — global tree_persons'ni sinxron tutadi.
/// Merge bo'lgan tugunlar uchun redirect orqali omon qolgan tugunga yoziladi.
/// Diff (S1 §13, пайванд 5; эга 2026-12-24 «розиман», «ҳа, албатта бошла»): фақат умумий майдонлар
/// ([TREE_SHARED_FIELDS]; сервер майдонлари ва CRM кўчирилмайди). Ёзув ЯНГИЛАНДИ — фақат ўзгарган ВА тугундан фарқли
/// майдонлар; ҳеч бири ўзгармаган бўлса (CRM, `linkPairKey`, вақт) тугунга тегилмайди — эски `updatePersonCrm` ва
/// эскирган нусха тугундаги янги боғланишни null қилмайди (аввал 8 майдон ҳар ёзувда null билан кўчарди — B14).
/// Ёзув ЯРАТИЛДИ, тугун бор — фақат тугундаги БЎШ майдонлар тўлади (null/бўш қиймат ЁЗИЛМАЙДИ). Тугун йўқ — эскидек
/// тўлиқ яратилади. S0 текширувлари (бегона, эгалик, қулф) ўзгармаган. Тугун ўзгарса — бошқа шахсий нусхалар ҳам
/// (эгаси, claimer «Мен»и; ёзувчидан ташқари — [syncPersonalCopies], I4); уларнинг триггери тугунни ўзгармаган деб топади.
exports.onRelativePersonWrite = functions.runWith(fnCaps.trigger()).firestore
  .document('relatives/{uid}/people/{pid}')
  .onWrite(async (change, context) => {
    const uid = context.params.uid;
    const pid = context.params.pid;
    const data = change.after.exists ? (change.after.data() || {}) : {};

    await syncRelativePhoneWatcherFromWrite(change, uid, pid, data);

    if (!change.after.exists) {
      // O'chirildi. Agar merge qilingan bo'lsa (redirect bor) — omon qolgan
      // tugunga tegmaymiz. Aks holda egasining shaxsiy tugunini o'chiramiz.
      const redir = await db.collection('tree_redirects').doc(pid).get();
      if (redir.exists) return null;
      // Boshqa hisobga ulangan (yoki boshqalar bog'langan — S1 §9.4, TREE_KEEP_SHARED_ON_DELETE) — daraxtda qoladi,
      // faqat shaxsiy egalik belgisi olinadi; aks holda tugun o'chadi. Tarix v2 `delete`, pending takliflar bekor.
      await treeCore.releaseOwnedNode(uid, pid, {
        personal: change.before.exists ? (change.before.data() || {}) : null, action: 'onRelativePersonWrite.delete',
      });
      return null;
    }

    // Қайси умумий майдонлар ўзгарди (ёзув янгиланган бўлса); ҳеч бири — тугунга ҳеч нарса (ўқиш ҳам йўқ).
    const created = !change.before.exists;
    const next = treeSharedOf(data);
    let keys = TREE_SHARED_FIELDS;
    if (!created) {
      const prev = treeSharedOf(change.before.data() || {});
      keys = TREE_SHARED_FIELDS.filter((k) => !sameVal(prev[k], next[k]));
      if (!keys.length) return null;
    }

    const [targetId, fatherId, motherId, spouseId] = await resolveTreeRedirects(
      [pid, data.fatherId || null, data.motherId || null, data.spouseId || null]);
    Object.assign(next, { fatherId, motherId, spouseId });

    // Мавжуд тугун (аудит H1; эга 2026-12-24 «буни чекла»): бошқа одамники ВА бошқа оилада бўлса — ҲЕЧ НАРСА
    // ёзилмайди (redirect'даги омон қолган тугунга ҳам); эгалик/компонент — фақат ўз ёки янги тугунига (оила ичида
    // ҳам бегона эгалик олинмайди); бошқа одам ҳисобига уланган тугуннинг шахсий майдонлари ёзилмайди (D-S2).
    const curSnap = await db.collection('tree_persons').doc(targetId).get();
    const cur = curSnap.exists ? (curSnap.data() || {}) : null;
    const owned = !cur || cur.ownerUid === uid;
    let componentId = '';
    if (targetId === pid || !owned) {
      const userSnap = await db.collection('users').doc(uid).get();
      const u = userSnap.data() || {};
      componentId = u.treeComponentId || treeComponentIdFor(uid);
      if (treeNodeIsForeign(cur, uid, componentId)) {
        console.warn(JSON.stringify({
          module: 'tree', action: 'onRelativePersonWrite', result: 'refused', errorCode: 'TREE_FOREIGN_NODE',
          user: uid.slice(-4), nodeId: treeLogId(targetId), redirected: targetId !== pid,
        }));
        return null;
      }
      if (targetId === pid && !u.treeComponentId) {
        await db.collection('users').doc(uid)
          .set({ treeComponentId: componentId }, { merge: true });
      }
    }

    let node;
    if (!cur) {
      // Тугун йўқ — эскидек тўлиқ яратиш (+ исм қисмлари, бор бўлса).
      node = { ...treeNodeFromRelative(data), fatherId, motherId, spouseId };
      for (const k of TREE_NAME_PARTS) if (next[k]) node[k] = next[k];
    } else {
      node = {};
      for (const k of keys) {
        if (created) {
          // Ёзув ЯРАТИЛДИ — фақат тугундаги бўш жой; бўш қиймат (null боғланиш) ЁЗИЛМАЙДИ.
          if (!sameVal(next[k], null) && sameVal(cur[k], null)) node[k] = next[k];
        } else if (!sameVal(next[k], cur[k])) {
          node[k] = next[k];
        }
      }
    }
    if (targetId === pid && owned) {
      // Oddiy egalik tuguni — komponent/egani belgilaymiz (borida — faqat farq qilsa).
      if (!cur || cur.ownerUid !== uid) node.ownerUid = uid;
      if (!cur || cur.componentId !== componentId) node.componentId = componentId;
    }
    // Redirect holatida: egalik/komponent/claim'ga tegmaymiz (omon qolgan
    // tugun boshqa foydalanuvchiniki bo'lishi mumkin).
    if (treeClaimedByOther(cur, uid)) node = omitTreeClaimedLocked(node);
    // Номаълум (placeholder) тугунга исм ёзилди — энди номаълум эмас (I5).
    if (cur && cur.isPlaceholder === true && String(node.fullName || '').trim()) node.isPlaceholder = false;
    if (!Object.keys(node).length) return null;

    await db.collection('tree_persons').doc(targetId).set({
      ...node,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
    const written = Object.keys(node).filter((k) => TREE_SHARED_FIELDS.includes(k));
    // Тарих v2 (S1 §11): тугун ҲАҚИҚАТАН ўзгарганда — эски рўйхат (addRelativePerson, форма) ва FamilyLinks ёзувидан.
    // Яратиш — `type:'create'`, таҳрир — `type:'edit'` + legacy data (S0 Undo мос; `before` — фақат умумий майдонлар).
    const histComp = (cur && cur.componentId) || node.componentId || componentId;
    if (!cur) {
      await treeCore.writeTreeHistoryV2(null, {
        type: 'create', kind: 'trigger_create', componentId: histComp, actorUid: uid,
        summary: `«${node.fullName || ''}» qo'shildi`, changes: treeCore.historyChangesOf(targetId, null, node, true),
        data: { nodeId: targetId, ownerUid: uid },
      });
    } else if (written.length) {
      const hb = {};
      const ha = {};
      for (const k of [...written, ...('isPlaceholder' in node ? ['isPlaceholder'] : [])]) {
        hb[k] = cur[k] === undefined ? null : cur[k];
        ha[k] = node[k];
      }
      await treeCore.writeTreeHistoryV2(null, {
        type: 'edit', kind: 'trigger_edit', componentId: histComp, actorUid: uid,
        summary: `«${cur.fullName || node.fullName || ''}» таҳрирланди`, changes: treeCore.historyChangesOf(targetId, hb, ha),
        data: { nodeId: targetId, ownerUid: cur.ownerUid || null, before: hb, lockedChanged: [] },
      });
    }
    if (cur && written.length) {
      await syncPersonalCopies(targetId, {
        node: { ...cur, ...node }, skipUid: uid, cleared: written.filter((k) => sameVal(node[k], null)),
      });
    }
    return null;
  });

/// Yangi foydalanuvchi profilini to'ldirganda — qarindosh kuzatuvchilarga xabar.
exports.onUserProfileReady = functions.runWith(fnCaps.trigger()).firestore
  .document('users/{uid}')
  .onWrite(async (change) => {
    const after = change.after.exists ? change.after.data() : null;
    if (!isUserProfileReady(after)) return null;
    const before = change.before.exists ? change.before.data() : null;
    const uid = change.after.id;

    if (!isUserProfileReady(before)) {
      await notifyWatchersForRegisteredUser(uid, after);
    }

    if (profileSelfFieldsChanged(before, after) || !isUserProfileReady(before)) {
      let selfId = after.treePersonId || null;
      if (!selfId) {
        const ensured = await ensureTreeForUid(uid);
        selfId = ensured.selfId;
      }
      if (selfId) await syncSelfRelativePerson(uid, selfId, after);
    }
    await familyBonusOnProfileWrite(uid, before, after);
    await inviteBonusOnProfileWrite(uid, before, after);
    return null;
  });

/**
 * «Таклиф бонуси» (эга 2026-12-26): фақат «рақам Telegram орқали тасдиқланди» ЎТИШида — шу одамнинг кутаётган таклиф
 * даъволари қайта кўрилади (invite_bonus.js onPhoneVerified). Грант ТАКЛИФ ҚИЛУВЧИнинг `incentiveBalance`ини ёзади — бу
 * ўтиш ЭМАС, такрор чақирув/цикл йўқ. Хато профил триггерини ва оилавий бонусни бузмайди (фақат лог). `inviteBonusApi` —
 * пастда `const` (TDZ): чақирув пайтида олинади.
 */
async function inviteBonusOnProfileWrite(uid, before, after) {
  try {
    const verified = (d) => phoneVerification.isPhoneVerified(d, uid);
    if (!verified(before) && verified(after)) await inviteBonusApi.onPhoneVerified(uid);
  } catch (e) {
    console.error(JSON.stringify({ module: 'invite_bonus', action: 'onProfileWrite', result: 'error', errorCode: 'INVITE_BONUS_TRIGGER_FAILED',
      userId: `***${String(uid).slice(-4)}`, msg: String((e && e.message) || e).slice(0, 200) }));
  }
}

/**
 * «AVA оилавий бонус» (SPEC §3): фақат ЎТИШларда — (а) профил тайёр бўлди, (б) рақам Telegram орқали тасдиқланди,
 * (в) туғилган сана пайдо бўлди; машина рақами ўзгарди/пайдо бўлди. Грант users'га `incentiveBalance` ёзади — бу ўтиш
 * ЭМАС, такрор чақирув/цикл йўқ (trigger loop 11-16…12-05 сабоғи). Хато профил триггерини бузмайди (фақат лог).
 */
async function familyBonusOnProfileWrite(uid, before, after) {
  try {
    const verified = (d) => phoneVerification.isPhoneVerified(d, uid);
    const birthOk = (d) => !!incentivesCore.parseBirthDate((d || {}).birthDate);
    const plateOf = (d) => require('./car_insurance').normalizePlate((d || {}).carPlate);
    const becameReady = !isUserProfileReady(before);
    const becameVerified = !verified(before) && verified(after);
    const birthAppeared = !birthOk(before) && birthOk(after);
    if (becameReady || becameVerified || birthAppeared) await familyBonusApi.grantRegistration(uid);
    if (becameVerified || birthAppeared) await retryWaitingTreeBonuses(uid);
    const plate = plateOf(after);
    if (plate && (plate !== plateOf(before) || becameReady || becameVerified)) await familyBonusApi.claimCarPlate(uid, after);
  } catch (e) {
    console.error(JSON.stringify({ module: 'family_bonus', action: 'onProfileWrite', result: 'error', errorCode: 'FAMILY_BONUS_TRIGGER_FAILED',
      userId: `***${String(uid).slice(-4)}`, msg: String((e && e.message) || e).slice(0, 200) }));
  }
}

/**
 * Кутаётган шажара бонуслари (SPEC §3.2, Q17): шу одам таклиф қилувчи ёки claim қилган, `bonus.state == 'waiting'`
 * (≤50 тадан) — муддати ўтмаган бўлса `pending` → treeBonusStep; ўтган бўлса `skipped WAIT_EXPIRED`.
 */
async function retryWaitingTreeBonuses(uid) {
  const key = canonicalUid(uid);
  const col = db.collection('tree_link_invites');
  const [a, b] = await Promise.all([
    col.where('fromUid', '==', key).where('bonus.state', '==', 'waiting').limit(50).get(),
    col.where('claim.uid', '==', key).where('bonus.state', '==', 'waiting').limit(50).get(),
  ]);
  const seen = new Set();
  let retried = 0;
  for (const d of [...a.docs, ...b.docs]) {
    if (seen.has(d.id)) continue;
    seen.add(d.id);
    const next = await db.runTransaction(async (t) => {
      const s = await t.get(d.ref);
      const bonus = (s.data() || {}).bonus || {};
      if (bonus.state !== 'waiting') return null;
      const untilMs = bonus.until && typeof bonus.until.toMillis === 'function' ? bonus.until.toMillis() : 0;
      const state = untilMs > Date.now() ? 'pending' : 'skipped';
      t.set(d.ref, { bonus: { ...bonus, state, ...(state === 'skipped' ? { code: 'WAIT_EXPIRED' } : {}) } }, { merge: true });
      return state;
    });
    if (next === 'pending') {
      await treeBonusStep(d.id).catch((e) => console.error(JSON.stringify({ module: 'family_bonus', action: 'retryWaiting', result: 'error',
        errorCode: 'TREE_BONUS_FAILED', inviteId: d.id, msg: String((e && e.message) || e).slice(0, 200) })));
      retried += 1;
    }
  }
  if (seen.size) console.log(JSON.stringify({ module: 'family_bonus', action: 'retryWaiting', result: 'ok', found: seen.size, retried }));
  return retried;
}

/// Shaxsiy qarindosh qo'shish — bitta id (relatives → mirror tree_persons).
exports.addRelativePerson = functions.https.onCall(async (data, context) => {
  const uid = datingCallerUid(context);
  await ensureTreeForUid(uid);

  const fullName = String(data.fullName || '').trim();
  if (!fullName) {
    throw new functions.https.HttpsError('invalid-argument', 'ism kerak');
  }

  const resolveRef = async (x) => {
    const s = String(x || '');
    if (!s) return null;
    return resolveTreeRedirect(s);
  };

  const birthDate = (data.birthDateMs != null && data.birthDateMs !== '')
    ? admin.firestore.Timestamp.fromMillis(Number(data.birthDateMs))
    : null;

  const fields = {
    fullName,
    firstName: String(data.firstName || '').trim(),
    lastName: String(data.lastName || '').trim(),
    patronymic: String(data.patronymic || '').trim(),
    gender: String(data.gender || ''),
    photoUrl: String(data.photoUrl || ''),
    photoPath: String(data.photoPath || ''),
    phone: String(data.phone || ''),
    address: String(data.address || ''),
    relationDegree: String(data.relationDegree || ''),
    side: String(data.side || ''),
    notes: String(data.notes || ''),
    birthDate,
    fatherId: await resolveRef(data.fatherId),
    motherId: await resolveRef(data.motherId),
    spouseId: await resolveRef(data.spouseId),
  };

  const ref = db.collection('relatives').doc(uid).collection('people').doc();
  await ref.set({
    ...fields,
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  });

  return { ok: true, personId: ref.id };
});

// Daraxt tugunini telefon raqamiga ulash taklifi (taklif → qabul) — S1 §10 ягона улаш йўли.
/// Шажара таклифи ва claim хабарлари (S1 §10; 3 тил — қабул қилувчи `appLang`и бўйича, family_links.js `notify` каби).
const TREE_LINK_NOTICE = Object.freeze({
  invite: {
    uz_Cyrl: { title: 'Оила шажараси — таклиф', body: '{name} сизни оила шажарасида «{node}» деб кўрсатди. Бу сизми?' },
    uz_Latn: { title: 'Oila şajarasi — taklif', body: '{name} sizni oila şajarasida «{node}» deb körsatdi. Bu sizmi?' },
    ru: { title: 'Семейное древо — приглашение', body: '{name} указал(а) вас в семейном древе как «{node}». Это вы?' },
  },
  claimed: {
    uz_Cyrl: { title: 'Оила шажараси', body: '{name} шажарадаги ўз ўрнини олди.' },
    uz_Latn: { title: 'Oila şajarasi', body: '{name} şajaradagi öz örnini oldi.' },
    ru: { title: 'Семейное древо', body: '{name} занял(а) своё место в древе.' },
  },
  // Эга 2026-12-25 «ҳа, 3 та уриниш ва хабарни қўш»: осилган claim чегарада бекор қилинди (таклиф қайта очиқ) —
  // ДАЪВОГАРГА. Тугма номи илова калити `famn_claim_yes` билан айнан бир хил.
  claim_gave_up: {
    uz_Cyrl: { title: 'Оила шажараси', body: 'Шажарага уланиш амалга ошмади. Таклифни қайта очиб, «Ҳа, бу менман»ни босинг.' },
    uz_Latn: { title: 'Oila şajarasi', body: 'Şajaraga ulaniş amalga oşmadi. Taklifni qayta oçib, «Ha, bu menman»ni bosing.' },
    ru: { title: 'Семейное древо', body: 'Не удалось присоединиться к древу. Откройте приглашение ещё раз и нажмите «Да, это я».' },
  },
});
const treeKinship = require('./tree_kinship');
const firstNameOf = (s) => String(s || '').trim().split(/\s+/)[0] || '';
const fillText = (s, p) => String(s).replace(/\{(\w+)\}/g, (m, k) => (p[k] == null ? m : String(p[k])));
async function treeUserDoc(key) {
  for (const id of [key, String(key).slice(3)]) {
    if (!id || id.length < 9) continue;
    const s = await db.collection('users').doc(id).get();
    if (s.exists) return { id: s.id, data: s.data() || {} };
  }
  return null;
}
async function treeNotify(userId, kind, params, extraData = {}) {
  try {
    const u = await treeUserDoc(userId);
    const lang = notifI18n.normalizeLang((u && u.data.appLang) || 'uz_Cyrl');
    const t = TREE_LINK_NOTICE[kind][lang] || TREE_LINK_NOTICE[kind].uz_Cyrl;
    await notifyUserInApp({
      userId, title: t.title, body: fillText(t.body, params), category: 'info', source: 'tree_link_invite',
      dataType: 'tree_link_invite', screen: 'relatives', tab: 'tree', extraData,
    });
  } catch (e) {
    console.warn(JSON.stringify({ module: 'tree', action: 'notify', result: 'error', errorCode: 'NOTIFY_FAILED', kind }));
  }
}

/// Тасдиқланмаган рақам + эски илова (телефон тасдиғини билмайди): «иловани янгиланг» (3 тил; эски илова матнни
/// `details.code` ENDPOINT_RETIRED бўйича ўз калитидан кўрсатади).
const TREE_LINK_UPDATE_APP_MESSAGES = Object.freeze({
  uz_Cyrl: 'Шажарага уланиш учун иловани янгиланг ва рақамингизни Telegram орқали тасдиқланг.',
  uz_Latn: 'Şajaraga ulaniş uçun ilovani yangilang va raqamingizni Telegram orqali tasdiqlang.',
  ru: 'Чтобы присоединиться к древу, обновите приложение и подтвердите номер через Telegram.',
});

/// Телефон тасдиғи МАЖБУРИЙ (эга 2026-12-24 D-S3, аудит H8; S1 §22а-1: таклиф юборувчи ҳам — Q7): `gateStage`дан
/// қатъи назар. `phoneVerifyAware: true` юборган (янги) илова — PHONE_NOT_VERIFIED (Telegram тасдиқлаш ойнаси);
/// бошқаси — у танийдиган ENDPOINT_RETIRED («…Иловани янгиланг.»), `reason` — асл код.
async function assertTreePhoneVerified(uid, data, action) {
  const pv = await phoneGate.statusFor(uid);
  if (pv.verified) return;
  const aware = !!data && data.phoneVerifyAware === true;
  console.warn(JSON.stringify({
    module: 'tree', action, result: 'refused', errorCode: phoneVerification.CODE,
    user: uid.slice(-4), stage: pv.stage, client: aware ? 'aware' : 'legacy',
  }));
  if (aware) throw phoneVerification.notVerifiedError(functions);
  throw new functions.https.HttpsError('failed-precondition', TREE_LINK_UPDATE_APP_MESSAGES.uz_Cyrl,
    { code: 'ENDPOINT_RETIRED', reason: phoneVerification.CODE, messages: TREE_LINK_UPDATE_APP_MESSAGES });
}

/// [nodeId] таклиф қилувчи ([fromSelfId]) учун ким — қариндошлик коди (кеш нусхадан; хато бўлса '').
async function treeRelationCodeFor(componentId, fromSelfId, nodeId) {
  try {
    const v = await treeCore.loadComponentView(componentId, { selfId: fromSelfId });
    const G = treeKinship.buildGraph(v.nodes || [], null);
    const r = treeKinship.kinshipFrom(G, fromSelfId).get(nodeId);
    return (r && r.code) || '';
  } catch (e) {
    return '';
  }
}

/**
 * Шажарадаги одамга «Таклиф юбориш» (S1 §10.1, K10; эга 2026-12-24 «розиман», «ҳа, албатта бошла»):
 * `{nodeId, channel?:'ava'|'telegram', toPhone?}`. Оиланинг ИСТАЛГАН аъзоси (тугун унинг компонентида ёки эгаси ўзи —
 * эски); тугун мавжуд, ҳисобга уланмаган, исми бор (`TREE_PLACEHOLDER_INVITE`), тирик (`TREE_NODE_DECEASED`).
 * Юборувчи рақамини тасдиқлаган бўлиши шарт (Q7 — [treeCore.TREE_INVITER_VERIFY_REQUIRED]).
 * `ava` (сукут, эски): `toPhone` мажбурий; қабул қилувчи аллақачон шу оилада — `TREE_ALREADY_IN_FAMILY`; такрор —
 * `{ok, alreadySent:true}`; push 3 тилда. `telegram`: бир марталик токен (фақат sha256 сақланади), 7 кун (Q1),
 * `toPhone` берилса — фақат шу рақам ола олади; жавоб `{ok, inviteId, url, expiresAtMs}` (клиент t.me/share ни ўзи йиғади).
 */
exports.sendTreeLinkInvite = functions.https.onCall(async (data, context) => {
  const started = Date.now();
  const fromUid = datingCallerUid(context);
  const d = data || {};
  const nodeId = String(d.nodeId || '');
  const channel = d.channel === 'telegram' ? 'telegram' : 'ava';
  const rawPhone = String(d.toPhone || '').trim();
  const toPhone = rawPhone ? canonicalUid(rawPhone) : '';
  if (!nodeId) {
    throw new functions.https.HttpsError('invalid-argument', 'nodeId required');
  }
  if ((channel === 'ava' || rawPhone) && (!toPhone || toPhone.length < 12)) {
    throw new functions.https.HttpsError('invalid-argument', 'telefon notogri');
  }
  if (toPhone && toPhone === fromUid) {
    throw new functions.https.HttpsError(
      'failed-precondition', 'ozingizni ulay olmaysiz');
  }
  if (treeCore.TREE_INVITER_VERIFY_REQUIRED) await assertTreePhoneVerified(fromUid, d, 'sendTreeLinkInvite');

  const nodeSnap = await db.collection('tree_persons').doc(nodeId).get();
  if (!nodeSnap.exists) {
    throw new functions.https.HttpsError('not-found', 'tugun yoq');
  }
  const node = nodeSnap.data();
  // S1 §9.3, §10.1: вафот этган ва номаълум (placeholder) одамга таклиф юборилмайди (3 тилда код).
  if (node.isDeceased === true) throw treeCore.treeError('TREE_NODE_DECEASED');
  if (node.isPlaceholder === true) throw treeCore.treeError('TREE_PLACEHOLDER_INVITE');

  const fromUserSnap = await db.collection('users').doc(fromUid).get();
  const fu = fromUserSnap.data() || {};
  const fromComponentId = fu.treeComponentId || treeComponentIdFor(fromUid);
  if (node.componentId !== fromComponentId && node.ownerUid !== fromUid) {
    throw new functions.https.HttpsError('permission-denied', 'sizniki emas');
  }
  if (node.claimedBy) {
    throw new functions.https.HttpsError(
      'failed-precondition', 'allaqachon ulangan');
  }

  let invitee = null;
  if (toPhone) {
    invitee = await treeUserDoc(toPhone);
    if (invitee && String(invitee.data.treeComponentId || '') === String(node.componentId || '')) {
      throw treeCore.treeError('TREE_ALREADY_IN_FAMILY', { nodeId }, { action: 'sendTreeLinkInvite', uid: fromUid, nodeId });
    }
  }
  if (channel === 'ava') {
    const dup = await db.collection('tree_link_invites')
      .where('fromNodeId', '==', nodeId)
      .where('toUid', '==', toPhone)
      .where('status', '==', 'pending')
      .limit(1).get();
    if (!dup.empty) return { ok: true, alreadySent: true, inviteId: dup.docs[0].id };
  }

  const fromName = String(fu.name || fu.fullName || fu.displayName || '');
  const nodeName = String(node.fullName || '');
  const relationCode = await treeRelationCodeFor(String(node.componentId || fromComponentId),
    String(fu.treePersonId || ''), nodeId);
  const base = {
    fromUid,
    fromComponentId,
    fromNodeId: nodeId,
    fromName,
    nodeName,
    fromFirstName: firstNameOf(fromName),
    nodeFirstName: firstNameOf(nodeName),
    relationCode,
    channel,
    status: 'pending',
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
  };
  if (channel === 'telegram') {
    const token = treeCore.newInviteToken();
    const inviteId = treeCore.inviteDocIdForToken(token);
    const expiresAtMs = Date.now() + treeCore.TREE_INVITE_LINK_TTL_DAYS * 86400000;
    await db.collection('tree_link_invites').doc(inviteId).create({
      ...base, toPhone: toPhone || null, toUid: null, inviteeOnAva: !!invitee,
      expiresAt: admin.firestore.Timestamp.fromMillis(expiresAtMs),
    });
    console.log(JSON.stringify({ module: 'tree', action: 'sendTreeLinkInvite', result: 'ok', channel, user: fromUid.slice(-4),
      nodeId: treeLogId(nodeId), inviteId, bound: !!toPhone, duration: Date.now() - started }));
    return { ok: true, inviteId, url: `${AVA_PUBLIC_BASE}/i/${token}`, expiresAtMs };
  }
  const invRef = await db.collection('tree_link_invites').add({
    ...base, toPhone, toUid: toPhone, inviteeOnAva: !!invitee,
  });
  await treeNotify(toPhone, 'invite', { name: firstNameOf(fromName) || 'Қариндош', node: nodeName || '—' },
    { inviteId: invRef.id });
  console.log(JSON.stringify({ module: 'tree', action: 'sendTreeLinkInvite', result: 'ok', channel, user: fromUid.slice(-4),
    nodeId: treeLogId(nodeId), inviteId: invRef.id, onAva: !!invitee, duration: Date.now() - started }));
  return { ok: true, inviteId: invRef.id };
});

/**
 * «Ҳа, бу менман» бонуси (S1 §10.4; миграцияда ЧАҚИРИЛМАЙДИ). Таклиф `accepted` ва `bonus.state == 'pending'` бўлмаса —
 * сақланган натижа. Муносабат — шажарадан (`directRelation`: таклиф қилувчининг «Мен»и I → олинган тугун X); фақат
 * `INVITE_RELATIONS`; «янги фойдаланувчи» пулни ҳимоялайди (пайванд 4): telegram — `family_invite_reminders` таклифдан
 * КЕЙИН яратилган ва backfill эмас; push — `inviteeOnAva === false` (майдон йўқ эски таклиф — янги ЭМАС).
 * Банд турмуш ўртоғи / чегара — claim бекор бўлмайди, фақат бонус йўқ.
 */
async function treeBonusStep(inviteId) {
  const invRef = db.collection('tree_link_invites').doc(inviteId);
  const inv = (await invRef.get()).data() || {};
  const b = inv.bonus || {};
  if (inv.status !== 'accepted' || b.state !== 'pending') return b.state ? b : null;
  // FamilyLinks жуфтлиги (миграция / hook) — бонус FamilyLinks'да берилган (аудит F6).
  if (inv.channel === 'familylinks') {
    const bonus = { state: 'skipped', code: 'MIGRATION' };
    await invRef.set({ bonus }, { merge: true });
    return bonus;
  }
  const claimer = String((inv.claim && inv.claim.uid) || inv.toUid || '');
  const done = async (bonus) => {
    await invRef.set({ bonus }, { merge: true });
    console.log(JSON.stringify({ module: 'tree', action: 'treeBonusStep', result: bonus.state, errorCode: bonus.code || undefined,
      inviteId, relation: bonus.relation || '', results: bonus.results || {} }));
    return bonus;
  };
  const fu = (await db.collection('users').doc(String(inv.fromUid || '-')).get()).data() || {};
  const iId = String(fu.treePersonId || '');
  const xId = String(inv.mergedInto || '');
  if (!iId || !xId || !claimer) return done({ state: 'skipped', code: 'RELATION_NOT_ELIGIBLE' });
  // «AVA оилавий бонус» ёқилган бўлса (эга 2026-12-24 D2): бобо/буви/набира ҳам — I ва X ота-оналари ўқилади (≤4).
  const fbCfg = await familyBonusApi.relativeConfig();
  const [iS, xS] = await db.getAll(db.collection('tree_persons').doc(iId), db.collection('tree_persons').doc(xId));
  // Аудит F4 (fixer 2026-12-24): муносабат X'нинг claim'дан ОЛДИНГИ боғланишларидан (`claim.xLinksBefore`, T2 ёзади) —
  // claimer ўз «Мен»ига олдиндан ёзган ҳаволалар (масалан, spouseId = таклиф қилувчи) бонус муносабатини ўзгартирмасин.
  const xLinksBefore = (inv.claim && inv.claim.xLinksBefore) || null;
  const nodes = [iS, xS].filter((s) => s.exists).map((s) => ({ id: s.id, ...(s.data() || {}),
    ...(s.id === xId && xLinksBefore ? xLinksBefore : {}) }));
  const refIds = [...new Set(nodes.flatMap((n) => [n.fatherId, n.motherId, n.spouseId]).filter(Boolean))];
  const red = refIds.length ? await db.getAll(...refIds.map((id) => db.collection('tree_redirects').doc(id))) : [];
  const redirectMap = {};
  for (const r of red) if (r.exists && (r.data() || {}).to) redirectMap[r.id] = r.data().to;
  if (fbCfg) {
    const fin = (id) => redirectMap[id] || id;
    const pIds = [...new Set(nodes.flatMap((n) => [n.fatherId, n.motherId]).filter(Boolean).map(fin))]
      .filter((id) => id !== iId && id !== xId).slice(0, 4);
    const pS = pIds.length ? await db.getAll(...pIds.map((id) => db.collection('tree_persons').doc(id))) : [];
    const parents = pS.filter((s) => s.exists).map((s) => ({ id: s.id, ...(s.data() || {}) }));
    nodes.push(...parents);
    const gIds = [...new Set(parents.flatMap((n) => [n.fatherId, n.motherId]).filter(Boolean))].filter((id) => !(id in redirectMap));
    const gRed = gIds.length ? await db.getAll(...gIds.map((id) => db.collection('tree_redirects').doc(id))) : [];
    for (const r of gRed) if (r.exists && (r.data() || {}).to) redirectMap[r.id] = r.data().to;
  }
  const relation = fbCfg ? treeKinship.bonusRelation(nodes, iId, xId, redirectMap) : treeKinship.directRelation(nodes, iId, xId, redirectMap);
  const allowedRelations = fbCfg ? familyLinksModule.BONUS_RELATIONS : familyLinksModule.INVITE_RELATIONS;
  if (!relation || !allowedRelations.includes(relation)) {
    return done({ state: 'skipped', code: 'RELATION_NOT_ELIGIBLE', relation: relation || '' });
  }
  const iNode = nodes.find((n) => n.id === iId) || {};
  const reverse = familyLinksModule.reverseRelation(relation, iNode.gender || fu.gender || '');
  if (!reverse) return done({ state: 'skipped', code: 'RELATION_NOT_ELIGIBLE', relation });
  let newUser = false;
  if (inv.channel === 'telegram') {
    const key = familyLinksModule.personKeyOf(claimer);
    const rs = key ? await db.collection(familyLinksModule.INVITE_REMINDERS).doc(key).get() : null;
    const r = rs && rs.exists ? (rs.data() || {}) : null;
    const rMs = r && r.createdAt && typeof r.createdAt.toMillis === 'function' ? r.createdAt.toMillis() : 0;
    const iMs = inv.createdAt && typeof inv.createdAt.toMillis === 'function' ? inv.createdAt.toMillis() : Infinity;
    newUser = !!r && r.source !== 'backfill_2026_11_30' && rMs > iMs;
  } else {
    newUser = inv.inviteeOnAva === false;
  }
  const xNode = nodes.find((n) => n.id === xId) || {};
  const fromKey = familyLinksModule.personKeyOf(inv.fromUid);
  const toKey = familyLinksModule.personKeyOf(claimer);
  const names = fromKey && toKey ? { [fromKey]: firstNameOf(fu.name || iNode.fullName), [toKey]: firstNameOf(xNode.fullName) } : null;
  // Аудит 2 (A2-4): link транзакцияси таклиф ҳали `accepted`лигини қайта текширади (Undo пойгаси — фаол link қолмасин).
  const r = await familyLinksApi.recordTreeLink({ fromKey, toKey, relation, reverse, treeInviteId: inviteId, newUser, names, fbConfig: fbCfg,
    treeInviteRef: invRef });
  if (r.waiting) {
    // Бир томон рақамини тасдиқламаган / туғилган санаси йўқ — retryDays (сукут 30, Q17) кутилади (onUserProfileReady).
    const retryDays = familyBonusModule.editableOf(fbCfg, 0).relative.retryDays;
    return done({
      state: 'waiting', relation, link: r.link, code: r.waitCode, results: r.results || {}, engine: 'family_bonus',
      until: admin.firestore.Timestamp.fromMillis(Date.now() + retryDays * 86400000), ...(r.pairKey ? { pairKey: r.pairKey } : {}),
    });
  }
  return done({
    state: r.link === 'accepted' || r.link === 'own' ? 'done' : 'skipped', relation, newUser, link: r.link,
    results: r.results || {}, ...(r.code ? { code: r.code } : {}), ...(r.pairKey ? { pairKey: r.pairKey } : {}),
    ...(r.engine ? { engine: r.engine } : {}),
  });
}

/**
 * Улаш таклифига жавоб — «Ҳа, бу менман» (S1 §10.3; эга 2026-12-24 «розиман», «ҳа, албатта бошла»): `{inviteId}` (эски)
 * ёки `{token}` (Telegram ҳаволаси), `accept`. Рад этиш: push таклифида ёки `toPhone` = чақирувчи бўлганда `declined`;
 * боғланмаган Telegram ҳаволасида ҳолат ЎЗГАРМАЙДИ (бегона ҳаволани ўчириб қўймасин). Қабул: телефон тасдиғи (D-S3) ва
 * таклиф юборувчи тасдиғи (Q7) → `treeCore.claimCore` (X омон қолади, кичик компонент ютилади, CRM ўчмайди) → таклиф
 * қилувчига хабар → бонус. Жавоб (эски шакл + қўшимча): `{ok, status, componentId, personId, conflicts?, bonus?}`.
 */
exports.respondTreeLinkInvite =
  functions.https.onCall(async (data, context) => {
    const uid = datingCallerUid(context);
    const d = data || {};
    const accept = d.accept === true;
    const token = typeof d.token === 'string' ? d.token.trim() : '';
    const inviteId = token ? (treeCore.inviteTokenValid(token) ? treeCore.inviteDocIdForToken(token) : '') : String(d.inviteId || '');
    if (!inviteId) {
      if (token) throw treeCore.treeError('TREE_INVITE_NOT_FOUND');
      throw new functions.https.HttpsError(
        'invalid-argument', 'inviteId required');
    }
    const invRef = db.collection('tree_link_invites').doc(inviteId);
    const invSnap = await invRef.get();
    if (!invSnap.exists) throw treeCore.treeError('TREE_INVITE_NOT_FOUND');
    const inv = invSnap.data() || {};
    const tg = inv.channel === 'telegram';
    if (!tg && inv.toUid !== uid) {
      throw new functions.https.HttpsError('permission-denied', 'sizniki emas');
    }
    if (tg && !token && inv.toUid !== uid && inv.fromUid !== uid) throw treeCore.treeError('TREE_INVITE_NOT_FOUND');
    const mine = (inv.status === 'claiming' || inv.status === 'accepted') && inv.claim && inv.claim.uid === uid;
    if (!accept) {
      if (tg && inv.toPhone !== uid) return { ok: true, status: inv.status };
      if (inv.status !== 'pending') return { ok: true, status: inv.status };
      await invRef.set({
        status: 'declined',
        respondedAt: admin.firestore.FieldValue.serverTimestamp(),
      }, { merge: true });
      return { ok: true, status: 'declined' };
    }
    if (!tg && inv.status !== 'pending' && !mine) return { ok: true, status: inv.status };

    await assertTreePhoneVerified(uid, d, 'respondTreeLinkInvite');
    if (!mine && !(await treeCore.inviterVerified(inv.fromUid))) {
      throw treeCore.treeError('TREE_INVITER_NOT_VERIFIED', {}, { action: 'respondTreeLinkInvite', uid, nodeId: inviteId });
    }
    const r = await treeCore.claimCore({ uid, invRef });
    if (r.status !== 'accepted') return { ok: true, status: r.status };
    if (!r.replay && !r.alreadySelf && r.fromUid) {
      const me = (await db.collection('users').doc(uid).get()).data() || {};
      await treeNotify(r.fromUid, 'claimed', { name: firstNameOf(me.name || me.fullName) || 'Қариндош' }, { inviteId });
    }
    let bonus = null;
    try {
      bonus = await treeBonusStep(inviteId);
    } catch (e) {
      console.error(JSON.stringify({ module: 'tree', action: 'treeBonusStep', result: 'error', errorCode: 'TREE_BONUS_FAILED',
        inviteId, msg: String((e && e.message) || e).slice(0, 200) }));
    }
    const out = { ok: true, status: 'accepted', componentId: r.componentId, personId: r.personId };
    if (r.conflicts && r.conflicts.length) out.conflicts = r.conflicts;
    if (bonus) out.bonus = { state: bonus.state, ...(bonus.code ? { code: bonus.code } : {}), results: bonus.results || {} };
    return out;
  });

/**
 * Осилиб қолган «Ҳа, бу менман» claim'лари (аудит F2, fixer 2026-12-24): callable узилса (timeout, илова ёпилди) claim
 * `claiming`да қолар, бошланган ижара бошқа claim'ларни тўсар, оила ярим кўчган бўларди; давом эттириш фақат claimer'нинг
 * ўзига боғлиқ эди. Ҳар 15 дақиқада `TREE_CLAIM_STALE_MS`дан эски claim'лар ЭГАСИ номидан давом эттирилади (қадамлар
 * идемпотент); FamilyLinks жуфтлигида бонус йўқ — жойлаштиришнинг қолган қадамлари; бошқасида — бонус қадами ва хабар.
 * Харажат: тикда 1 сўров (`status == 'claiming'`, одатда 0 натижа).
 * Аудит 2 (fix2 2026-12-24): сўров doc id тартибида саҳифаланади (янги claim'лар эскисини яширмайди); тугай олмайдиган
 * claim бекор қилинади (claimCore → abortClaim); `accepted` + `bonus.state == 'pending'` (5 дақ.дан эски) — бонус қадами
 * қайта (+1 сўров, одатда 0 натижа).
 */
exports.treeClaimJanitor = fnCaps.schedule(functions.runWith(fnCaps.scheduler()).pubsub, 'every 15 minutes')
  .onRun(async () => {
    const rows = await treeCore.resumeStaleClaims();
    for (const r of rows) {
      // Чегарада (3 уриниш) бекор қилинган claim — даъвогарга битта «қайта босинг» хабари (ўрин resumeStaleClaims'да
      // транзакцияда олинган; treeNotify хатони ўзи логлайди — janitor'ни бузмайди).
      if (r.notifyUid) await treeNotify(r.notifyUid, 'claim_gave_up', {}, { inviteId: r.inviteId });
      if (r.status !== 'accepted') continue;
      try {
        if (r.channel === 'familylinks') {
          if (r.pairKey) {
            await treeCore.placeFamilyLinkInTree(r.pairKey, { runId: 'janitor',
              maxAbsorb: require('./tree_fl_place').TREE_FL_HOOK_MAX_ABSORB });
          }
          continue;
        }
        await treeBonusStep(r.inviteId);
        if (r.fromUid && r.claimUid) {
          const me = (await db.collection('users').doc(r.claimUid).get()).data() || {};
          await treeNotify(r.fromUid, 'claimed', { name: firstNameOf(me.name || me.fullName) || 'Қариндош' }, { inviteId: r.inviteId });
        }
      } catch (e) {
        console.error(JSON.stringify({ module: 'tree', action: 'treeClaimJanitor', result: 'error', errorCode: 'TREE_CLAIM_POST_FAILED',
          inviteId: r.inviteId, msg: String((e && e.message) || e).slice(0, 200) }));
      }
    }
    // Аудит 2 (A2-3): `accepted`дан кейин йиқилган бонус қадами (callable/ensureMyTree/janitor `.catch`) — бу ерда қайта
    // (5 дақиқадан эски; treeBonusStep идемпотент: ҳолат `pending` бўлмаса — сақланган натижа, грант t.create).
    let bonusRetried = 0;
    // Сўров хатоси (масалан, индекс) claim давомини бузмасин — фақат лог.
    const bonusRows = await treeCore.pendingBonuses().catch((e) => {
      console.error(JSON.stringify({ module: 'tree', action: 'treeClaimJanitor.bonus', result: 'error', errorCode: 'TREE_BONUS_QUERY_FAILED',
        msg: String((e && e.message) || e).slice(0, 200) }));
      return [];
    });
    for (const d of bonusRows) {
      try {
        await treeBonusStep(d.id);
        bonusRetried += 1;
      } catch (e) {
        console.error(JSON.stringify({ module: 'tree', action: 'treeClaimJanitor.bonus', result: 'error', errorCode: 'TREE_BONUS_FAILED',
          inviteId: d.id, msg: String((e && e.message) || e).slice(0, 200) }));
      }
    }
    // M9/M2 (REVIEW_pre_C): йиқилган оилавий бонус грантлари (рўйхат / қариндош томони) — қайта уриниш (≤20/тик,
    // идемпотент). Бўш навбат — 1 ўқиш. Хато janitor'ни бузмайди.
    const fbRetry = await familyBonusApi.runRetries().catch((e) => {
      console.error(JSON.stringify({ module: 'family_bonus', action: 'runRetries', result: 'error', errorCode: 'FAMILY_BONUS_RETRY_SWEEP_FAILED',
        msg: String((e && e.message) || e).slice(0, 200) }));
      return null;
    });
    console.log(JSON.stringify({ module: 'tree', action: 'treeClaimJanitor', result: 'ok', resumed: rows.length,
      accepted: rows.filter((r) => r.status === 'accepted').length, bonusRetried, familyBonusRetries: fbRetry ? fbRetry.due : -1 }));
    return null;
  });

/// Komponent ichida ikki tugunni birlashtirish (dedup, Faza 3).
/// mergeId → keepId; barcha refs qayta yo'naltiriladi, redirect yoziladi.
exports.mergeTreePersons = functions.https.onCall(async (data, context) => {
  const uid = datingCallerUid(context);
  const keepId = String(data.keepId || '');
  const mergeId = String(data.mergeId || '');
  if (!keepId || !mergeId || keepId === mergeId) {
    throw new functions.https.HttpsError('invalid-argument', 'keepId/mergeId');
  }

  const keepSnap = await db.collection('tree_persons').doc(keepId).get();
  const mergeSnap = await db.collection('tree_persons').doc(mergeId).get();
  if (!keepSnap.exists || !mergeSnap.exists) {
    throw new functions.https.HttpsError('not-found', 'tugun yoq');
  }
  const keep = keepSnap.data();
  const merge = mergeSnap.data();

  const userSnap = await db.collection('users').doc(uid).get();
  const myComp = (userSnap.data() || {}).treeComponentId || '';
  if (!myComp || keep.componentId !== myComp || merge.componentId !== myComp) {
    throw new functions.https.HttpsError(
      'permission-denied', 'bir komponentda emas');
  }
  if (keep.claimedBy && merge.claimedBy && keep.claimedBy !== merge.claimedBy) {
    throw new functions.https.HttpsError('failed-precondition',
      'ikkalasi ham hisobga ulangan — birlashtirib bolmaydi');
  }
  // Бошқа одамнинг AVA ҳисобига уланган тугун (эга 2026-12-24 D-S1/D-S2): омон қолади фақат ўзи (keep) ва унинг
  // исм/сана/расм/жинси ўзгармайди; бошқа тугунга қўшиб юбориб бўлмайди (эски илова keep'ни claimed'дан танлайди).
  if (treeClaimedByOther(merge, uid)) {
    throw treeClaimedLockedError('mergeTreePersons', uid, mergeId, ['merge']);
  }
  // Аудит 2 (fix2 2026-12-24, A2-1): «Ҳа, бу менман» claim'идаги тугун (тирик `claimLock`) ёки claim кўчираётган оила
  // (компонент ижараси — claimer ўз «Мен»ини бошқа тугунга қўшса T2 ҳеч қачон ўтмасди) — бирлаштирилмайди. Пойга: ўқиш
  // ва ёзиш орасида claim бошланса — пастдаги `lastUpdateTime` шарти batch'ни йиқитади (claim T1 X'га қулф ёзади).
  if (treeCore.treeClaimLockLive(keep) || treeCore.treeClaimLockLive(merge) || await treeCore.claimLeaseBusy(myComp)) {
    throw treeCore.treeError('TREE_CLAIM_IN_PROGRESS', {}, { action: 'mergeTreePersons', uid, nodeId: mergeId });
  }
  // S1 §22а-1а (D-S3 = claim; эга 2026-12-24 «розиман»): бирлаштириш орқали ҳисоб БОШҚА тугунга кўчса (чақирувчининг
  // «Мен»и бировнинг ёзувига қўшилади — у энди уники бўлади) — чақирувчи рақамини Telegram орқали тасдиқлаган бўлиши шарт.
  if (merge.claimedBy === uid && !keep.claimedBy) {
    await assertTreePhoneVerified(uid, data, 'mergeTreePersons');
  }
  const keepLocked = treeClaimedByOther(keep, uid);

  const clean = (x) => (x && x !== keepId && x !== mergeId) ? x : null;
  const pick = (a, b) => clean(a) || clean(b) || null;

  // Undo uchun snapshot.
  const keepBefore = {
    fatherId: keep.fatherId || null,
    motherId: keep.motherId || null,
    spouseId: keep.spouseId || null,
    photoUrl: keep.photoUrl || '',
    birthDate: keep.birthDate || null,
    claimedBy: keep.claimedBy || null,
  };
  const referrers = [];

  let batch = db.batch();
  let ops = 0;
  let firstCommit = true;
  const flush = async () => {
    if (ops > 0) {
      try {
        await batch.commit();
      } catch (e) {
        // FAILED_PRECONDITION (9) биринчи batch'да: keep/merge ўқилгандан кейин ўзгарган (масалан, claim бошланди) —
        // ҳеч нарса ёзилмаган, фойдаланувчи қайта уринади.
        if (firstCommit && e && e.code === 9) {
          throw treeCore.treeError('TREE_STALE', {}, { action: 'mergeTreePersons', uid, nodeId: mergeId });
        }
        throw e;
      }
      firstCommit = false;
      batch = db.batch();
      ops = 0;
    }
  };

  // Аудит 2: keep/merge ўқилгандан бери ўзгармаган бўлсин (`lastUpdateTime` — орада claim қулфи ёки бошқа ёзув тушса,
  // БИРИНЧИ batch бутунлай йиқилади: keep, redirect, users, merge ўчириши шу batch'да; ҳаволалар кейинги batch'ларда).
  batch.update(db.collection('tree_persons').doc(keepId), {
    fatherId: pick(keep.fatherId, merge.fatherId),
    motherId: pick(keep.motherId, merge.motherId),
    spouseId: pick(keep.spouseId, merge.spouseId),
    ...(keepLocked ? {} : {
      photoUrl: keep.photoUrl || merge.photoUrl || '',
      birthDate: keep.birthDate || merge.birthDate || null,
    }),
    claimedBy: keep.claimedBy || merge.claimedBy || null,
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  }, { lastUpdateTime: keepSnap.updateTime });
  ops++;

  batch.set(db.collection('tree_redirects').doc(mergeId), {
    to: keepId,
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  ops++;

  // mergeId hisobga ulangan bo'lsa — o'sha foydalanuvchi treePersonId'sini ko'chir.
  if (merge.claimedBy) {
    batch.set(db.collection('users').doc(merge.claimedBy),
      { treePersonId: keepId }, { merge: true });
    ops++;
  }

  batch.delete(db.collection('tree_persons').doc(mergeId), { lastUpdateTime: mergeSnap.updateTime });
  ops++;

  const comp = await db.collection('tree_persons')
    .where('componentId', '==', myComp).get();
  for (const d of comp.docs) {
    if (d.id === mergeId || d.id === keepId) continue;
    const dd = d.data();
    const upd = {};
    const fields = [];
    if (dd.fatherId === mergeId) { upd.fatherId = keepId; fields.push('fatherId'); }
    if (dd.motherId === mergeId) { upd.motherId = keepId; fields.push('motherId'); }
    if (dd.spouseId === mergeId) { upd.spouseId = keepId; fields.push('spouseId'); }
    if (fields.length) {
      referrers.push({ id: d.id, fields });
      upd.updatedAt = admin.firestore.FieldValue.serverTimestamp();
      batch.set(d.ref, upd, { merge: true });
      ops++;
      if (ops >= 400) await flush();
    }
  }

  await flush();

  const relativeRefChanges =
    await rewriteComponentRelativeRefs(myComp, mergeId, keepId);
  let relativeSnapshot = null;
  if (merge.ownerUid) {
    relativeSnapshot = await snapshotRelativePersonDoc(merge.ownerUid, mergeId);
    await deleteRelativePersonDocAdmin(merge.ownerUid, mergeId);
  }

  await writeTreeHistory({
    type: 'merge',
    componentId: myComp,
    actorUid: uid,
    summary: `«${keep.fullName || merge.fullName}» — такрорлар бирлаштирилди`,
    data: {
      keepId,
      mergeId,
      keepBefore,
      mergedNode: stripServerFields(merge),
      referrers,
      claimUid: merge.claimedBy || null,
      relativeRefChanges,
      relativeSnapshot,
    },
  });

  // Keep'нинг шахсий нусхалари (эгаси ва claimer «Мен»и) тугундагидек (S1, I4): бирлаштириш берган боғланиш/расм/сана.
  await syncPersonalCopies(keepId, { actorUid: uid });

  return { ok: true, keepId };
});

/// Tarixdagi amalni qaytarish (Undo) — merge va link uchun (Faza 4).
exports.undoTreeOperation = functions.https.onCall(async (data, context) => {
  const uid = datingCallerUid(context);
  const historyId = String(data.historyId || '');
  if (!historyId) {
    throw new functions.https.HttpsError('invalid-argument', 'historyId');
  }
  const hRef = db.collection('tree_history').doc(historyId);
  const hSnap = await hRef.get();
  if (!hSnap.exists) {
    throw new functions.https.HttpsError('not-found', 'topilmadi');
  }
  const h = hSnap.data();
  if (h.undone) return { ok: true, alreadyUndone: true };
  // S1 §11: `undoable:false` (claim, ўчириш, undo ёзуви…) — қайтарилмайди.
  if (h.undoable === false) {
    throw new functions.https.HttpsError('failed-precondition', 'bu amal qaytarib bolmaydi');
  }

  // Ruxsat: shu komponent a'zosi yoki admin.
  const userSnap = await db.collection('users').doc(uid).get();
  const myComp = (userSnap.data() || {}).treeComponentId || '';
  if (myComp !== h.componentId) {
    throw new functions.https.HttpsError('permission-denied', 'komponent emas');
  }
  // Аудит 2 (fix2 2026-12-24, A2-1): оилани ҳозир «Ҳа, бу менман» claim'и кўчирмоқда (компонент ижараси) — Undo тугунларни
  // ўчириши/бошқа оилага кўчириши мумкин (claim'нинг T2'си ҳеч қачон ўтмасди) — claim тугагач.
  if (await treeCore.claimLeaseBusy(myComp)) {
    throw treeCore.treeError('TREE_CLAIM_IN_PROGRESS', {}, { action: 'undoTreeOperation', uid, nodeId: historyId });
  }
  // S1 §11 (эга 2026-12-24 «розиман», «ҳа, албатта бошла»): v2 ёзуви (янги callable'лар) — умумий ишловчи (майдон
  // текшируви: кейин ўзгарган бўлса TREE_UNDO_CONFLICT). Legacy ёзувлар — пастдаги мавжуд тармоқлар.
  // S1 §10.3, §11: «Ҳа, бу менман» claim'и — махсус қайтариш (компонентлар ажралади, S тикланади, «Мен» X → S);
  // шу claim берган FamilyLinks боғланиши (`source:'tree'`) → `unlinked` (бонус қайтарилмайди, қайта берилмайди).
  if (h.v === 2 && h.type === 'claim') {
    const r = await treeCore.undoClaim({ uid, hRef });
    if (r.inviteId && !r.alreadyUndone) {
      const inv = (await db.collection('tree_link_invites').doc(r.inviteId).get()).data() || {};
      // Аудит 2 (A2-4): бонус қадами link'ни ёзиб, `bonus.pairKey`ни ҳали ёзмаган бўлиши мумкин — жуфтлик калити таклиф
      // қилувчи ва claimer'дан ҳисобланади (unlinkTreeLink фақат шу таклиф берган `source:'tree'` link'ни ёпади).
      const fk = familyLinksModule.personKeyOf(r.fromUid);
      const ck = familyLinksModule.personKeyOf(r.claimUid);
      const pairKey = (inv.bonus && inv.bonus.pairKey) || (fk && ck && fk !== ck ? familyLinksModule.pairKeyOf(fk, ck) : '');
      if (pairKey) await familyLinksApi.unlinkTreeLink({ pairKey, treeInviteId: r.inviteId });
    }
    return { ok: true, ...(r.alreadyUndone ? { alreadyUndone: true } : {}) };
  }
  if (h.v === 2 && h.undo) return treeCore.undoV2({ uid, myComp, hRef });

  const d = h.data || {};
  let batch = db.batch();
  let ops = 0;
  const flush = async () => {
    if (ops > 0) {
      await batch.commit();
      batch = db.batch();
      ops = 0;
    }
  };
  const bump = () => {
    ops++;
    return ops >= 400 ? flush() : Promise.resolve();
  };
  const tp = (id) => db.collection('tree_persons').doc(id);
  // «Эскирган» undo (шарҳ 2026-12-24): тарих ёзуви улаш бекор қилинишидан ОЛДИН бўлиши мумкин. Ҳар тармоқ ўзи
  // ёзадиган тугунларни ЖОРИЙ ҳолатда текширади ([treeNodeEditable] — saveTreeNode қоидаси): бегонаси бўлса бутун амал
  // рад (TREE_FOREIGN_NODE); йўқ бўлиб кетган ёрдамчи тугунга ёзилмайди (бўш тугун пайдо бўлмасин). Шахсий ёзувлар
  // (relatives) — фақат эгаси ҳозир шу оилада бўлса.
  const loadNodes = async (ids) => {
    const snaps = await getDocsByPath([...new Set(ids.filter(Boolean))].map(tp));
    return (id) => {
      const s = snaps.get(tp(id).path);
      return s && s.exists ? (s.data() || {}) : null;
    };
  };
  const assertEditable = (node, id) => {
    if (node && !treeNodeEditable(node, uid, myComp)) throw treeForeignNodeError('undoTreeOperation', uid, id);
  };
  const ts = () => admin.firestore.FieldValue.serverTimestamp();

  if (h.type === 'merge') {
    const referrers = d.referrers || [];
    const nodeOf = await loadNodes([d.keepId, ...referrers.map((r) => r.id)]);
    const keep = nodeOf(d.keepId);
    if (!keep) throw new functions.https.HttpsError('not-found', 'tugun yoq');
    assertEditable(keep, d.keepId);
    for (const r of referrers) assertEditable(nodeOf(r.id), r.id);
    // Бирлаштирилган тугун эгаси ва ҳисоби (claimUid) ҳам ҳозир шу оилада бўлсин: акс ҳолда тугун бу оилада бегона
    // эгаси билан тикланар, унинг шахсий ёзуви ва `users.treePersonId`си бошқа оиладан ўзгарарди.
    const mergedOwner = (d.mergedNode || {}).ownerUid || '';
    const snapOwner = (d.relativeSnapshot || {}).ownerUid || '';
    const members = await treeUsersInComp(
      [mergedOwner, snapOwner, d.claimUid, ...(d.relativeRefChanges || []).map((c) => c.ownerUid)], myComp);
    const member = (id) => id === uid || members.has(id);
    for (const id of [mergedOwner, snapOwner, d.claimUid]) {
      if (id && !member(id)) throw treeForeignNodeError('undoTreeOperation', uid, d.mergeId);
    }
    // Қулф ЖОРИЙ тугун бўйича (S1 §22а-2, edit-undo каби; эга 2026-12-24 «розиман»): бирлаштиришдан кейин keep'нинг
    // ҳисоби (claimedBy) ўзгарган бўлса — бошқа одам эгаллаган ёки ҳисоб бошқа тугунга ўтган — эски тарих ёзуви орқали
    // ҳисоб ҳам, унинг исм/санаси ҳам ўзгармайди (аввал ЭСКИ claimer бўйича: у ўзи бекор қилса бугунги эгасининг тугуни
    // тўлиқ қайтарилиб, ҳисоб эски claimer'га қайтарди). Бирлаштиришдан кейинги ҳисоб = keepBefore ёки claimUid.
    const kb = d.keepBefore || {};
    if ((keep.claimedBy || null) !== (kb.claimedBy || d.claimUid || null)) {
      throw treeClaimedLockedError('undoTreeOperation', uid, d.keepId, ['claimedBy']);
    }
    // mergeId tugunini tiklash.
    batch.set(tp(d.mergeId), {
      ...stripServerFields(d.mergedNode || {}),
      updatedAt: ts(),
    });
    await bump();
    batch.delete(db.collection('tree_redirects').doc(d.mergeId));
    await bump();
    // referrerlarni mergeId'ga qaytarish.
    for (const r of referrers) {
      if (!nodeOf(r.id)) continue;
      const upd = {};
      for (const f of r.fields) upd[f] = d.mergeId;
      upd.updatedAt = ts();
      batch.set(tp(r.id), upd, { merge: true });
      await bump();
    }
    // keep maydonlarini avvalgi holatga. Undo'дан кейин ҳам бошқа одам ҳисобида қоладиган keep (D-S2): расм/сана
    // (шу одамнинг ўзи кейин ўзгартирган бўлиши мумкин) қайтарилмайди — фақат боғланишлар ва claim. Жорий ҳисоб
    // (юқорида текширилди) бирлаштириш олиб келгани бўлса (claimUid) — у mergeId'га қайтади, keep тўлиқ тикланади.
    const keepRestore = {
      fatherId: kb.fatherId || null,
      motherId: kb.motherId || null,
      spouseId: kb.spouseId || null,
      photoUrl: kb.photoUrl || '',
      birthDate: kb.birthDate || null,
      claimedBy: kb.claimedBy || null,
      updatedAt: ts(),
    };
    const keepStaysOther = !!keep.claimedBy && keep.claimedBy === (kb.claimedBy || null) && keep.claimedBy !== uid;
    batch.set(tp(d.keepId), keepStaysOther ? omitTreeClaimedLocked(keepRestore) : keepRestore, { merge: true });
    await bump();
    if (d.claimUid) {
      batch.set(db.collection('users').doc(d.claimUid),
        { treePersonId: d.mergeId }, { merge: true });
      await bump();
    }
    await flush();
    await undoRelativeRefChanges((d.relativeRefChanges || []).filter((c) => member(c.ownerUid)), d.keepId, d.mergeId);
    if (d.relativeSnapshot) await restoreRelativePersonDoc(d.relativeSnapshot);
    // Keep'нинг шахсий нусхалари тикланган тугундагидек (S1, I4).
    await syncPersonalCopies(d.keepId, { actorUid: uid });
  } else if (h.type === 'link') {
    const targetReferrers = d.targetReferrers || [];
    const toRefChanges = d.toRefChanges || [];
    const moved = (d.toRestamped || []).filter((id) => id !== d.survivorId);
    const nodeOf = await loadNodes(
      [d.survivorId, ...targetReferrers.map((r) => r.id), ...toRefChanges.map((r) => r.id), ...moved]);
    const survivor = nodeOf(d.survivorId);
    if (!survivor) throw new functions.https.HttpsError('not-found', 'tugun yoq');
    assertEditable(survivor, d.survivorId);
    for (const id of [...targetReferrers.map((r) => r.id), ...toRefChanges.map((r) => r.id), ...moved]) {
      assertEditable(nodeOf(id), id);
    }
    const inviter = (d.victimNode || {}).ownerUid || '';
    const snapOwner = (d.victimRelativeSnapshot || {}).ownerUid || '';
    const members = await treeUsersInComp([inviter, snapOwner, ...(d.usersRestamped || []),
      ...(d.relativeRefChanges || []).map((c) => c.ownerUid)], myComp);
    const member = (id) => id === uid || members.has(id);
    for (const id of [inviter, snapOwner]) {
      if (id && !member(id)) throw treeForeignNodeError('undoTreeOperation', uid, d.victimId);
    }
    // Қулф ЖОРИЙ тугун бўйича (S1 §22а-2, edit-undo каби): улашдан кейин survivor'нинг ҳисоби — уни қабул қилган одам
    // (тарих actorUid). Бошқа бўлса (кейин бошқа одам эгаллаган) — эски тарих орқали ҳисоб ва исм/сана ўзгармайди.
    if ((survivor.claimedBy || null) !== (h.actorUid || null)) {
      throw treeClaimedLockedError('undoTreeOperation', uid, d.survivorId, ['claimedBy']);
    }
    // victim tugunini tiklash.
    batch.set(tp(d.victimId), {
      ...stripServerFields(d.victimNode || {}),
      updatedAt: ts(),
    });
    await bump();
    batch.delete(db.collection('tree_redirects').doc(d.victimId));
    await bump();
    // target ichidagi referrerlarni va toRefChanges'ni victim'ga qaytarish.
    for (const r of [...targetReferrers, ...toRefChanges]) {
      if (!nodeOf(r.id)) continue;
      const upd = {};
      for (const f of r.fields) upd[f] = d.victimId;
      upd.updatedAt = ts();
      batch.set(tp(r.id), upd, { merge: true });
      await bump();
    }
    // survivor'ni avvalgi komponent/holatga. Қабул қилган одамнинг ўзи бекор қилмаса (D-S2): расм/сана қайтарилмайди —
    // уларни у кейин профилидан ўзгартирган бўлиши мумкин; оила, claim ва боғланишлар қайтади. Қулф — ЖОРИЙ ҳисоб
    // бўйича (S1 §22а-2; юқорида у қабул қилган одам экани текширилди).
    const sb = d.survivorBefore || {};
    const survivorRestore = {
      componentId: sb.componentId || d.meComp,
      claimedBy: sb.claimedBy || null,
      fatherId: sb.fatherId || null,
      motherId: sb.motherId || null,
      spouseId: sb.spouseId || null,
      photoUrl: sb.photoUrl || '',
      birthDate: sb.birthDate || null,
      updatedAt: ts(),
    };
    batch.set(tp(d.survivorId),
      treeClaimedByOther(survivor, uid) ? omitTreeClaimedLocked(survivorRestore) : survivorRestore, { merge: true });
    await bump();
    // toRestamped tugunlarni meComp'ga qaytarish (survivor allaqachon yuqorida).
    for (const id of moved) {
      if (!nodeOf(id)) continue;
      batch.set(tp(id), { componentId: d.meComp, updatedAt: ts() }, { merge: true });
      await bump();
    }
    // Улаш ПАЙТИДА қабул қилган томон (usersRestamped) яратган тугунлар ҳам ўз оиласига қайтади (шарҳ 2026-12-24):
    // аввал фақат улаш пайтидаги рўйхат қайтарилар, кейин яратилганлари бу оилада бегона эгаси билан қоларди. Бу
    // оиладаги одамнинг ҳисобига уланган тугун (claimedBy бу томон эмас) — қолади.
    const back = new Set((d.usersRestamped || []).filter((id) => members.has(id)));
    if (back.size) {
      const skip = new Set([d.survivorId, ...moved]);
      const inTarget = await db.collection('tree_persons').where('componentId', '==', myComp).get();
      for (const doc of inTarget.docs) {
        if (skip.has(doc.id)) continue;
        const n = doc.data() || {};
        if (!back.has(n.ownerUid) || (n.claimedBy && !back.has(n.claimedBy))) continue;
        batch.set(doc.ref, { componentId: d.meComp, updatedAt: ts() }, { merge: true });
        await bump();
      }
    }
    await flush();
    // usersRestamped'ni meComp'ga qaytarish — фақат ҳозир шу оилада бўлганлари (ўчирилган ҳисоб қайта яратилмайди).
    let b2 = db.batch();
    let o2 = 0;
    for (const id of back) {
      b2.set(db.collection('users').doc(id),
        { treeComponentId: d.meComp }, { merge: true });
      o2++;
      if (o2 >= 400) {
        await b2.commit();
        b2 = db.batch();
        o2 = 0;
      }
    }
    if (o2 > 0) await b2.commit();
    await undoRelativeRefChanges((d.relativeRefChanges || []).filter((c) => member(c.ownerUid)), d.survivorId, d.victimId);
    if (d.victimRelativeSnapshot) {
      await restoreRelativePersonDoc(d.victimRelativeSnapshot);
    }
    // taklifni bekor qilamiz (qayta yuborish mumkin).
    if (d.inviteId) {
      await db.collection('tree_link_invites').doc(d.inviteId).set(
        { status: 'undone' }, { merge: true });
    }
    // Survivor («Мен») шахсий ёзуви тикланган тугундагидек (S1, I4).
    await syncPersonalCopies(d.survivorId, { actorUid: uid });
  } else if (h.type === 'edit') {
    // Tahrirni avvalgi qiymatlarga qaytarish.
    let before = d.before || {};
    const cur = (await loadNodes([d.nodeId]))(d.nodeId);
    if (!cur) throw new functions.https.HttpsError('not-found', 'tugun yoq');
    assertEditable(cur, d.nodeId);
    // Бошқа одамнинг AVA ҳисобига уланган тугун (эга 2026-12-24 D-S2): қулфланган майдон ҲАҚИҚАТАН ўзгарса — рад;
    // акс ҳолда фақат боғланишлар қайтарилади (тугунга ҳам, эгасининг шахсий ёзувига ҳам). Таҳрир ўзи ўзгартирган
    // қулфланган майдонлар (`lockedChanged`, шарҳ 2026-12-24'дан ёзилади) бўйичагина — эгасининг кейинги профил
    // ўзгариши (расм, исм) хато эмас; эски ёзувда йўқ — аввалгидек барчаси солиштирилади.
    if (treeClaimedByOther(cur, uid)) {
      const want = Array.isArray(d.lockedChanged)
        ? Object.fromEntries(d.lockedChanged.filter((k) => k in before).map((k) => [k, before[k]]))
        : before;
      const changed = treeClaimedLockChanges(cur, want);
      if (changed.length) throw treeClaimedLockedError('undoTreeOperation', uid, d.nodeId, changed);
      before = omitTreeClaimedLocked(before);
    }
    batch.set(tp(d.nodeId), {
      ...before,
      updatedAt: ts(),
    }, { merge: true });
    await bump();
    // Egasining relatives/people'siga ham qaytarish (эгаси ҳозир шу оилада бўлса).
    if (d.ownerUid && (d.ownerUid === uid || (await treeUsersInComp([d.ownerUid], myComp)).has(d.ownerUid))) {
      const relRef = db.collection('relatives').doc(d.ownerUid)
        .collection('people').doc(d.nodeId);
      const relSnap = await relRef.get();
      if (relSnap.exists) {
        batch.set(relRef, {
          ...before,
          updatedAt: ts(),
        }, { merge: true });
        await bump();
      }
    }
    await flush();
    // Бошқа нусха (claimer «Мен»и) ҳам тикланган тугундагидек (S1, I4); атайлаб бўш қайтган майдонлар — бўшатилади.
    await syncPersonalCopies(d.nodeId, {
      actorUid: uid,
      cleared: Object.keys(before).filter((k) => TREE_SHARED_FIELDS.includes(k) && sameVal(before[k], null)),
    });
  } else if (h.type === 'create') {
    // Yaratilgan tugunni o'chirish.
    const cur = (await loadNodes([d.nodeId]))(d.nodeId);
    assertEditable(cur, d.nodeId);
    // Кейин бошқа одамнинг AVA ҳисобига уланган тугун (унинг «Мен»и бўлиши мумкин) ўчирилмайди (D-S2, шарҳ 2026-12-24).
    if (treeClaimedByOther(cur, uid)) throw treeClaimedLockedError('undoTreeOperation', uid, d.nodeId, ['delete']);
    batch.delete(tp(d.nodeId));
    await bump();
    if (d.ownerUid && (d.ownerUid === uid || (await treeUsersInComp([d.ownerUid], myComp)).has(d.ownerUid))) {
      batch.delete(db.collection('relatives').doc(d.ownerUid)
        .collection('people').doc(d.nodeId));
      await bump();
    }
    await flush();
  } else {
    throw new functions.https.HttpsError(
      'failed-precondition', 'bu amal qaytarib bolmaydi');
  }

  await hRef.set({
    undone: true,
    undoneAt: admin.firestore.FieldValue.serverTimestamp(),
    undoneBy: uid,
  }, { merge: true });

  return { ok: true };
});

/// Shaxsiy qarindoshni o'chirish — server (Admin SDK), subcollection + tree tozalash.
exports.deleteRelativePerson = functions.https.onCall(async (data, context) => {
  const uid = datingCallerUid(context);
  const personId = String(data.personId || '');
  if (!personId) {
    throw new functions.https.HttpsError('invalid-argument', 'personId required');
  }

  const ref = db.collection('relatives').doc(uid).collection('people').doc(personId);
  const snap = await ref.get();
  if (!snap.exists) return { ok: true, alreadyDeleted: true };

  const row = snap.data() || {};
  if (row.isSelf === true) {
    throw new functions.https.HttpsError(
      'failed-precondition', 'men yozuvini ochirish mumkin emas');
  }
  // Аудит 2 (fix2 2026-12-24, A2-1): тугун ҳозир «Ҳа, бу менман» claim'ида — ҲЕЧ НАРСА ўчирилмайди (альбом ҳам), claim
  // тугагач қайта уриниш (эски илова хато матнини кўрсатади). Пойга (ўқишдан кейин claim бошланса) — releaseOwnedNode
  // тугунни ўчирмайди, фақат эгаликни олади.
  const treeNode = await db.collection('tree_persons').doc(personId).get();
  if (treeNode.exists && treeCore.treeClaimLockLive(treeNode.data() || {})) {
    throw treeCore.treeError('TREE_CLAIM_IN_PROGRESS', {}, { action: 'deleteRelativePerson', uid, nodeId: personId });
  }

  const photosSnap = await ref.collection('photos').get();
  // Албом файллари Storage'дан ҳам (S7, аудит 2026-12-07): аввал фақат Firestore ёзувлари ўчарди, файллар
  // `relatives/{uid}/…` да абадий қоларди. Йўлни клиент ёзади — фақат ЎЗ папкаси (`ownedStoragePath`).
  // Файл ёзувдан ОЛДИН ўчирилади: ёзув ўчиб файл қолса, уни кейин топиб бўлмайди. Файл йўқ бўлса — зарарсиз.
  // Қариндошнинг асосий сурати (`photoUrl`) бу ерда ЎЧИРИЛМАЙДИ: уни илова ўзи ўчиради ва у бошқа
  // фойдаланувчи эгаллаган дарахт тугунида ҳам кўриниши мумкин.
  const albumPaths = [...new Set(photosSnap.docs.map((d) => {
    const p = d.data() || {};
    return ownedStoragePath(p.storagePath || storagePathFromUrl(p.url), 'relatives', uid);
  }).filter(Boolean))];
  if (albumPaths.length) {
    try {
      const bucket = admin.storage().bucket();
      await Promise.all(albumPaths.map((p) => bucket.file(p).delete({ignoreNotFound: true})
        .catch((e) => console.error('deleteRelativePerson storage:', p, e.message || e))));
    } catch (e) {
      console.error('deleteRelativePerson storage:', e.message || e);
    }
  }
  let batch = db.batch();
  let ops = 0;
  const flush = async () => {
    if (ops > 0) {
      await batch.commit();
      batch = db.batch();
      ops = 0;
    }
  };
  for (const p of photosSnap.docs) {
    batch.delete(p.ref);
    ops++;
    if (ops >= 400) await flush();
  }
  batch.delete(ref);
  ops++;
  await flush();

  // tree_persons — onRelativePersonWrite ham ishlaydi; bu yerda aniq tozalash (битта транзакция — триггер билан тарих
  // бир марта ёзилади; S1 §9.4: бошқалар боғланган тугун қолади, pending таклифлар бекор).
  const redir = await db.collection('tree_redirects').doc(personId).get();
  if (!redir.exists) {
    await treeCore.releaseOwnedNode(uid, personId, { personal: row, action: 'deleteRelativePerson' });
  }

  // Boshqa qarindoshlardagi osilib qolgan havolalar.
  const peopleSnap = await db.collection('relatives').doc(uid)
    .collection('people').get();
  batch = db.batch();
  ops = 0;
  for (const doc of peopleSnap.docs) {
    const d = doc.data() || {};
    const upd = {};
    if (d.fatherId === personId) upd.fatherId = null;
    if (d.motherId === personId) upd.motherId = null;
    if (d.spouseId === personId) upd.spouseId = null;
    if (Object.keys(upd).length) {
      upd.updatedAt = admin.firestore.FieldValue.serverTimestamp();
      batch.set(doc.ref, upd, { merge: true });
      ops++;
      if (ops >= 400) await flush();
    }
  }
  if (ops > 0) await batch.commit();

  return { ok: true };
});

/// Daraxt tugunini yaratish/tahrirlash (umumiy tahrir, Faza 5).
/// tree_persons — struktura uchun yagona manba; egasining relatives/people'si
/// ham sinxron tutiladi (mirror bilan zid kelmasligi uchun).
/// S1 (эга 2026-12-24 «розиман», «ҳа, албатта бошла»): яратишда тугун ҳам шу ерда — шахсий ёзув билан битта batch'да
/// (жавобдан кейин тугун дарҳол бор; триггер кейин фақат бўш жойни тўлдиради — no-op). Таҳрир — 3 томонлама
/// ([treeChangedFields]): асос — чақирувчининг шахсий ёзуви (йўқ бўлса — тугун); асосга тенг майдон ёзилмайди (эски
/// рўйхат формаси эскирган нусхадан тўлса ҳам тугундаги янги боғланиш/исм/сана бузилмайди); S0 қулфи — фақат ўзгарган
/// майдонлар; тугунда аллақачон шу қиймат — ёзилмайди; ҳеч нарса ўзгармаса — ёзув ва тарих йўқ. Нусхалар — эгаси ва
/// claimer «Мен»и ([syncPersonalCopies], I4). Тарих `edit` — `before`да фақат ёзилган майдонлар (undo шуларни қайтаради).
exports.saveTreeNode = functions.https.onCall(async (data, context) => {
  const uid = datingCallerUid(context);
  const me = await ensureTreeForUid(uid);
  const myComp = me.componentId;
  const ts = () => admin.firestore.FieldValue.serverTimestamp();

  const nodeId = String(data.nodeId || '');
  const norm = (x) => {
    const s = String(x || '');
    return s && s !== nodeId ? s : null;
  };
  const fields = {
    fullName: String(data.fullName || '').trim(),
    firstName: String(data.firstName || '').trim(),
    lastName: String(data.lastName || '').trim(),
    patronymic: String(data.patronymic || '').trim(),
    gender: String(data.gender || ''),
    photoUrl: String(data.photoUrl || ''),
    photoPath: String(data.photoPath || ''),
    birthDate: (data.birthDateMs != null && data.birthDateMs !== '')
      ? admin.firestore.Timestamp.fromMillis(Number(data.birthDateMs))
      : null,
    fatherId: norm(data.fatherId),
    motherId: norm(data.motherId),
    spouseId: norm(data.spouseId),
  };
  if (!fields.fullName) {
    throw new functions.https.HttpsError('invalid-argument', 'ism kerak');
  }

  // YARATISH — bitta id: relatives → mirror (addRelativePerson bilan bir xil).
  if (!nodeId) {
    const resolveRef = async (x) => {
      const s = String(x || '');
      if (!s) return null;
      return resolveTreeRedirect(s);
    };
    const createFields = {
      ...fields,
      fatherId: await resolveRef(data.fatherId),
      motherId: await resolveRef(data.motherId),
      spouseId: await resolveRef(data.spouseId),
    };
    const ref = db.collection('relatives').doc(uid).collection('people').doc();
    const batch = db.batch();
    batch.create(db.collection('tree_persons').doc(ref.id), {
      ...createFields,
      ownerUid: uid,
      componentId: myComp,
      createdBy: uid,
      createdAt: ts(),
      updatedAt: ts(),
    });
    batch.create(ref, {
      ...createFields,
      createdAt: ts(),
      updatedAt: ts(),
    });
    await batch.commit();
    // Тарих v2 (S1 §11): `kind:'legacy_save'`, `type:'create'` + legacy data (S0 Undo — мавжуд тармоқ).
    await treeCore.writeTreeHistoryV2(null, {
      type: 'create',
      kind: 'legacy_save',
      componentId: myComp,
      actorUid: uid,
      actorNodeId: me.selfId,
      summary: `«${fields.fullName}» qo'shildi`,
      changes: treeCore.historyChangesOf(ref.id, null, createFields, true),
      data: { nodeId: ref.id, ownerUid: uid },
    });
    return { ok: true, nodeId: ref.id };
  }

  // TAHRIRLASH — тугун ва чақирувчининг шахсий ёзуви (3 томонлама асос) битта getAll'да.
  const ref = db.collection('tree_persons').doc(nodeId);
  const myRef = db.collection('relatives').doc(uid).collection('people').doc(nodeId);
  const [snap, mySnap] = await db.getAll(ref, myRef);
  if (!snap.exists) {
    throw new functions.https.HttpsError('not-found', 'tugun yoq');
  }
  const node = snap.data();
  const allowed = node.componentId === myComp
    || node.ownerUid === uid
    || node.claimedBy === uid;
  if (!allowed) {
    throw new functions.https.HttpsError('permission-denied', 'ruxsat yoq');
  }
  const base = mySnap.exists ? (mySnap.data() || {}) : node;
  let patch = {};
  for (const k of treeChangedFields(base, fields)) patch[k] = fields[k];
  // Бошқа одамнинг AVA ҳисобига уланган тугун (эга 2026-12-24 D-S2): исм/сана (+ расм/жинс) ҲАҚИҚАТАН ўзгарса — рад;
  // ўзгармаса ҳам улар ёзилмайди (тугунга ҳам, эгасининг шахсий ёзувига ҳам), боғланишлар — аввалгидек.
  // Қайси қулфланган майдонлар ҳақиқатан ўзгаргани тарихга ҳам ёзилади (`lockedChanged`): undo фақат шулар бўйича
  // текширади — эгасининг кейинги профил ўзгариши undo'ни тўсмасин (шарҳ 2026-12-24). S1: фақат асосдан ўзгарган
  // майдонлар текширилади — эскирган нусхадаги эски исм/сана (асосга тенг) хато бермайди.
  const lockedByOther = treeClaimedByOther(node, uid);
  const lockedChanged = treeClaimedLockChanges(node, patch);
  if (lockedByOther && lockedChanged.length) {
    throw treeClaimedLockedError('saveTreeNode', uid, nodeId, lockedChanged);
  }
  if (lockedByOther) patch = omitTreeClaimedLocked(patch);

  for (const k of TREE_LINK_FIELDS) if (patch[k]) patch[k] = await resolveTreeRedirect(patch[k]);
  // Тугунда аллақачон шу қиймат — ёзилмайди (исм — калит, сана — бир кун, қолгани — қиймат).
  if ('fullName' in patch && treeNameKey(patch.fullName) === treeNameKey(node.fullName)) {
    for (const k of ['fullName', ...TREE_NAME_PARTS]) delete patch[k];
  }
  if ('birthDate' in patch && treeDateSame(patch.birthDate, node.birthDate)) delete patch.birthDate;
  for (const k of ['photoUrl', 'gender', ...TREE_LINK_FIELDS]) if (k in patch && sameVal(patch[k], node[k])) delete patch[k];
  if (!('photoUrl' in patch)) delete patch.photoPath;
  // Номаълум (placeholder) тугунга исм ёзилди — энди номаълум эмас (I5).
  if (patch.fullName && node.isPlaceholder === true) patch.isPlaceholder = false;
  if (!Object.keys(patch).length) {
    console.log(JSON.stringify({
      module: 'tree', action: 'saveTreeNode', result: 'noop', user: uid.slice(-4), nodeId: treeLogId(nodeId),
    }));
    return { ok: true, nodeId };
  }

  const before = {};
  for (const k of Object.keys(patch)) {
    const empty = (k === 'birthDate' || TREE_LINK_FIELDS.includes(k)) ? null : '';
    before[k] = node[k] === undefined || node[k] === null ? empty : node[k];
  }

  await ref.set({
    ...patch,
    updatedAt: ts(),
  }, { merge: true });

  // Шахсий нусхалар (эгаси ва claimer «Мен»и) — фақат фарқли майдонлар. Нусха эгаси ҳозир шу оилада бўлса ёки
  // чақирувчининг ўзи (шарҳ 2026-12-24): улаш бекор қилингач бу оилада қолиб кетган тугуннинг эгаси бошқа оилада — унинг
  // шахсий ёзуви ўзгармайди (акс ҳолда унинг триггери тугунни шу қийматлар билан ўз оиласига олиб ўтарди).
  await syncPersonalCopies(nodeId, {
    node: { ...node, ...patch },
    actorUid: uid,
    cleared: Object.keys(patch).filter((k) => TREE_SHARED_FIELDS.includes(k) && sameVal(patch[k], null)),
  });

  // Тарих v2 (S1 §11): эски йўллардан spouseId ўзгариши ҳам шу ерда қайд қилинади (pastMarriages ёзилмайди, §9.2);
  // `undo` юки йўқ — Undo мавжуд `edit` тармоғида (S0 қулфи билан).
  await treeCore.writeTreeHistoryV2(null, {
    type: 'edit',
    kind: 'legacy_save',
    componentId: node.componentId || myComp,
    actorUid: uid,
    actorNodeId: me.selfId,
    summary: `«${patch.fullName || node.fullName || fields.fullName}» таҳрирланди`,
    changes: treeCore.historyChangesOf(nodeId, before, patch),
    data: { nodeId, ownerUid: node.ownerUid || null, before, lockedChanged },
  });

  return { ok: true, nodeId };
});

// «AVA оилавий тармоғи» 1-босқич (S1, эга 2026-12-24 «розиман», «ҳа, албатта бошла»): янги шажара callable'лари —
// getFamilyView (кеш нусха + fingerprint). `tree_family.js`; ёрдамчилар — `tree_core.js` (treeCore).
require('./tree_family').attachTreeFamily(exports, {
  functions, db, admin, fnCaps, treeCore, datingCallerUid, canonicalUid, notifyUserInApp,
  publicBase: AVA_PUBLIC_BASE, playUrl: AVA_PLAY_URL, apkUrl: AVA_APP_DOWNLOAD_PAGE,
});

// «Таклиф бонуси» (эга 2026-12-26, «1-вариант»): шахсий ҳавола `/r/<code>` орқали келиб рўйхатдан ўтган ҳар бир янги
// одам учун таклиф қилувчига AVA бонуси. Конфиг — incentive_programs/ava_invite_bonus (сукут OFF; сумма ва чекловларни
// админ киритади). getMyInviteLink, claimInvite, adminGet/SetInviteBonusConfig, inviteBonusPage. `invite_bonus.js`.
const inviteBonusApi = require('./invite_bonus').attachInviteBonus(exports, {
  functions, db, admin, fnCaps, callerPhone, requireCallerRole, notifyUserInApp,
  isPhoneVerified: phoneVerification.isPhoneVerified,
  publicBase: AVA_PUBLIC_BASE, playUrl: AVA_PLAY_URL, apkUrl: AVA_APP_DOWNLOAD_PAGE,
});

// «AVA оилавий тармоғи» S5 (эга 2026-12-24 §17а/§17б): оилавий хабарлар, маросим янгилаш/бекор, альбомлар, тасдиқ, робот
// эслатмалари. Ягона созлама `settings/family_network` (family_config.js; ҳужжат йўқ = OFF).
const familyCfgApi = require('./family_config').attachFamilyConfig(exports, {
  functions, db, admin, requireCallerRoles, callerUid: datingCallerUid,
});
require('./family_messages').attachFamilyMessages(exports, {
  functions, db, admin, fnCaps, treeCore, datingCallerUid, canonicalUid, notifyUserInApp, phoneGate, cfgApi: familyCfgApi,
});
require('./family_robot').attachFamilyRobot(exports, {
  functions, db, admin, fnCaps, treeCore, canonicalUid, notifyUserInApp, cfgApi: familyCfgApi,
});

// ══════════════════════════════════════
// CARPET WASH — gilam yuvish
// ══════════════════════════════════════

const CARPET_WASH_STATUSES = new Set([
  'new',
  'accepted',
  'pickup_ready',
  'pickup_in_delivery',
  'picked_up',
  'washing',
  'drying',
  'ready',
  'return_ready',
  'return_in_delivery',
  'delivered',
  'completed',
  'cancelled',
]);

async function loadCarpetWashOrderOrThrow(orderId) {
  const id = String(orderId || '').trim();
  if (!id) {
    throw new functions.https.HttpsError('invalid-argument', 'orderId required');
  }
  const snap = await db.collection('carpet_wash_orders').doc(id).get();
  if (!snap.exists) {
    throw new functions.https.HttpsError('not-found', 'order not found');
  }
  return { ref: snap.ref, data: snap.data() || {}, id };
}

/**
 * F5 (audit 2026-10-16): buyurtma hujjati va idempotentlik hujjati BITTA
 * tranzaksiyada. Avval idem.get → order.set → idem.set alohida edi: parallel
 * bir xil kalit bir nechta buyurtma yaratardi. `idemDocId` bo'sh bo'lsa —
 * kalitsiz, oddiy yaratish (cheklov yo'q).
 */
async function createOrderIdempotent(orderRef, payload, idemDocId) {
  if (!idemDocId) {
    await orderRef.set(payload);
    return { ok: true, orderId: orderRef.id };
  }
  const idemRef = db.collection('wallet_idempotency').doc(idemDocId);
  return db.runTransaction(async (t) => {
    const idemSnap = await t.get(idemRef);
    if (idemSnap.exists) {
      const prev = idemSnap.data() || {};
      return { ok: true, orderId: String(prev.orderId || ''), idempotent: true };
    }
    t.set(orderRef, payload);
    t.set(idemRef, {
      orderId: orderRef.id,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    return { ok: true, orderId: orderRef.id };
  });
}

/** Ixtiyoriy koordinata: berilsa chekli va diapazonda bo'lishi shart (aks holda invalid-argument). */
function parseOptionalGeoPoint(data) {
  const lat = data.pickupLat != null ? Number(data.pickupLat) : null;
  const lng = data.pickupLng != null ? Number(data.pickupLng) : null;
  if ((lat !== null && (!Number.isFinite(lat) || Math.abs(lat) > 90))
    || (lng !== null && (!Number.isFinite(lng) || Math.abs(lng) > 180))) {
    throw new functions.https.HttpsError('invalid-argument', 'pickupLat/pickupLng out of range');
  }
  return { pickupLat: lat, pickupLng: lng };
}

/** Mijoz: gilam yuvish buyurtmasi yaratish. */
exports.placeCarpetWashOrder = functions.https.onCall(async (data, context) => {
  try {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Authentication required');
    }

    const idempotencyKey = String(data.idempotencyKey || '').trim();
    if (idempotencyKey) {
      const idemRef = db.collection('wallet_idempotency').doc('carpet_' + idempotencyKey);
      const idemSnap = await idemRef.get();
      if (idemSnap.exists) {
        const prev = idemSnap.data() || {};
        return { ok: true, orderId: String(prev.orderId || ''), idempotent: true };
      }
    }

    const carpetCount = parseInt(String(data.carpetCount || 0), 10);
    const pickupAddress = String(data.pickupAddress || '').trim();
    const note = String(data.note || '').trim();
    const pickupLat = data.pickupLat != null ? Number(data.pickupLat) : null;
    const pickupLng = data.pickupLng != null ? Number(data.pickupLng) : null;

    if (!Number.isFinite(carpetCount) || carpetCount < 1 || carpetCount > 20) {
      throw new functions.https.HttpsError('invalid-argument', 'carpetCount 1..20');
    }
    if (pickupAddress.length < 5) {
      throw new functions.https.HttpsError('invalid-argument', 'pickupAddress required');
    }

    const callerUid = canonicalUid(callerPhone(context));
    if (!callerUid || callerUid.length < 9) {
      throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
    }

    const uid9 = userUid(callerPhone(context));
    const uid12 = callerUid;
    let userRef = db.collection('users').doc(uid12);
    let userSnap = await userRef.get();
    if (!userSnap.exists && uid9 !== uid12) {
      userRef = db.collection('users').doc(uid9);
      userSnap = await userRef.get();
    }
    if (!userSnap.exists) {
      throw new functions.https.HttpsError('not-found', 'user not found');
    }

    const userData = userSnap.data() || {};
    const customerPhone = canonicalUid(String(userData.phone || callerPhone(context)));
    const customerName = String(userData.name || userData.fullName || '').trim();
    const customerId = userRef.id;

    const orderRef = db.collection('carpet_wash_orders').doc();
    const payload = {
      customerId,
      customerPhone,
      customerName,
      pickupAddress,
      carpetCount,
      note,
      priceMode: 'admin',
      finalPrice: 0,
      status: 'new',
      pickupCourierId: '',
      returnCourierId: '',
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    };
    if (Number.isFinite(pickupLat)) payload.pickupLat = pickupLat;
    if (Number.isFinite(pickupLng)) payload.pickupLng = pickupLng;
    Object.assign(payload, geoReportStamp(userData));

    return await createOrderIdempotent(orderRef, payload, idempotencyKey ? 'carpet_' + idempotencyKey : '');
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('placeCarpetWashOrder:', e);
    const msg = e && e.message ? String(e.message) : 'placeCarpetWashOrder failed';
    throw new functions.https.HttpsError('internal', msg);
  }
});

/**
 * Admin ўтишлари (custody занжири, CLAUDE.md 15). Курьер қадамлари —
 * `pickup_ready → pickup_in_delivery → picked_up` ва `return_ready →
 * return_in_delivery → completed` — ФАҚАТ курьер callable'ларида. Аввал
 * админ ҳар қандай статусни ёза оларди: «Ювиш» `pickup_in_delivery`да
 * ҳам кўринарди (курьер «олиб кетдим» қадами кейин рад бўлиб, вазифа
 * курьер рўйхатидан йўқоларди), «Бекор» эса гилам AVA қўлида турганда ҳам
 * ишларди. Бекор — гилам мижоздан олинмагунча (`picked_up`гача).
 */
const CARPET_ADMIN_TRANSITIONS = {
  new: ['accepted', 'cancelled'],
  accepted: ['pickup_ready', 'cancelled'],
  pickup_ready: ['cancelled'],
  // B1 (ega qarori 2026-10-16): kuryer yo'qolsa/javob bermasa admin vazifani
  // kuryerdan olib qo'yadi (release) - kuryer maydonlari tozalanadi, audit.
  pickup_in_delivery: ['cancelled', 'pickup_ready'],
  return_in_delivery: ['return_ready'],
  picked_up: ['washing'],
  washing: ['drying'],
  drying: ['ready'],
  ready: ['return_ready'],
};

/**
 * B1: release qirralari (`from -> to`) va tozalanadigan kuryer maydonlari.
 * Faqat admin callable'i ishlatadi; kuryer callable'lari o'zgarmagan.
 */
const CARPET_RELEASE_EDGES = {
  pickup_in_delivery: {
    to: 'pickup_ready', courierField: 'pickupCourierId', arrivedField: 'pickupArrivedAt',
  },
  return_in_delivery: {
    to: 'return_ready', courierField: 'returnCourierId', arrivedField: 'returnArrivedAt',
  },
};

/** Admin: gilam yuvish statusini o'zgartirish. */
exports.adminSetCarpetWashStatus = functions.https.onCall(async (data, context) => {
  try {
    const adminUid = await assertOpsAdmin(String(data.adminPhone || ''), context);
    const orderId = String(data.orderId || '').trim();
    const status = String(data.status || '').trim();
    const finalPriceRaw = data.finalPrice;

    if (!orderId) {
      throw new functions.https.HttpsError('invalid-argument', 'orderId required');
    }
    if (!CARPET_WASH_STATUSES.has(status)) {
      throw new functions.https.HttpsError('invalid-argument', 'Invalid status');
    }

    const ref = db.collection('carpet_wash_orders').doc(orderId);
    await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) {
        throw new functions.https.HttpsError('not-found', 'order not found');
      }
      const od = snap.data() || {};
      const cur = String(od.status || '');
      if (cur === status) return; // такрор босиш — ўзгармайди
      const allowed = CARPET_ADMIN_TRANSITIONS[cur] || [];
      if (!allowed.includes(status)) {
        console.warn(JSON.stringify({
          action: 'adminSetCarpetWashStatus', result: 'refused',
          errorCode: 'CARPET_TRANSITION_NOT_ALLOWED', orderId, from: cur, to: status,
          userId: adminUid,
        }));
        throw new functions.https.HttpsError(
            'failed-precondition', 'CARPET_TRANSITION_NOT_ALLOWED', { from: cur, to: status });
      }
      const patch = {
        status,
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      };
      if (finalPriceRaw != null && finalPriceRaw !== '') {
        const finalPrice = parseInt(String(finalPriceRaw), 10);
        if (Number.isFinite(finalPrice) && finalPrice >= 0) {
          patch.finalPrice = finalPrice;
        }
      }
      // B1: release - kuryer maydonlari shu tranzaksiyada tozalanadi + audit.
      const rel = CARPET_RELEASE_EDGES[cur];
      if (rel && rel.to === status) {
        const releasedCourierId = String(od[rel.courierField] || '');
        patch[rel.courierField] = '';
        patch[rel.arrivedField] = admin.firestore.FieldValue.delete();
        t.set(db.collection('admin_audit').doc(), {
          kind: 'carpet_task_release', actor: adminUid, target: orderId,
          from: cur, to: status, reason: String(data.reason || '').trim().slice(0, 300),
          detail: { releasedCourierId },
          at: admin.firestore.FieldValue.serverTimestamp(),
        });
        console.log(JSON.stringify({
          action: 'adminSetCarpetWashStatus', result: 'released', orderId, from: cur, to: status,
          userId: adminUid,
        }));
      }
      // Mijoz tasdig'i kutilayotgan bo'lsa (D2/D7) holat o'zgargach belgi ma'nosiz: tozalanadi.
      Object.assign(patch, customerConfirm.clearPatch(od));
      t.update(ref, patch);
    });
    return { ok: true, orderId, status };
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('adminSetCarpetWashStatus:', e);
    const msg = e && e.message ? String(e.message) : 'adminSetCarpetWashStatus failed';
    throw new functions.https.HttpsError('internal', msg);
  }
});

/**
 * `mode`: vazifani OLISH — 'new' (standart); olingan vazifani bajarish —
 * 'finish' (to'xtatilgan kuryer ham tugatadi; egalik har funksiyada
 * `Not your … task` bilan tekshiriladi).
 */
async function assertCourierCaller(courierPhone, context, mode = COURIER_AUTH_MODES.new) {
  const courierDigits = assertCourierPhone(courierPhone);
  const caller = callerPhone(context);
  if (canonicalUid(caller) !== canonicalUid(courierDigits)) {
    throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
  }
  return resolveAuthorizedCourierUid(courierPhone, mode);
}

/** Kuryer: gilam olish vazifasini olish (pickup_ready → pickup_in_delivery). */
exports.courierClaimCarpetPickup = functions.https.onCall(async (data, context) => {
  try {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Login required');
    }
    const orderId = String(data.orderId || '').trim();
    const courierId = await assertCourierCaller(String(data.courierPhone || ''), context);
    if (!orderId) {
      throw new functions.https.HttpsError('invalid-argument', 'orderId required');
    }

    const orderRef = db.collection('carpet_wash_orders').doc(orderId);
    await db.runTransaction(async (t) => {
      const snap = await t.get(orderRef);
      if (!snap.exists) {
        throw new functions.https.HttpsError('not-found', 'order not found');
      }
      const cur = snap.data() || {};
      const curStatus = String(cur.status || '');
      const existingCourier = String(cur.pickupCourierId || '');

      if (curStatus === 'pickup_in_delivery' && existingCourier === courierId) {
        return;
      }
      if (curStatus !== 'pickup_ready') {
        throw new functions.https.HttpsError('failed-precondition', 'not pickup_ready');
      }
      if (existingCourier && existingCourier !== courierId) {
        throw new functions.https.HttpsError('failed-precondition', 'already claimed');
      }

      t.update(orderRef, {
        status: 'pickup_in_delivery',
        pickupCourierId: courierId,
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
    });

    return { ok: true, orderId };
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('courierClaimCarpetPickup:', e);
    const msg = e && e.message ? String(e.message) : 'courierClaimCarpetPickup failed';
    throw new functions.https.HttpsError('internal', msg);
  }
});

/** Kuryer: gilam manzilga etib keldi (pickup yoki return) — qo'ng'iroqli xabar. */
exports.courierMarkCarpetArrived = functions.https.onCall(async (data, context) => {
  try {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Login required');
    }
    const orderId = String(data.orderId || '').trim();
    const leg = String(data.leg || 'pickup').trim().toLowerCase();
    const courierId = await assertCourierCaller(
      String(data.courierPhone || ''), context, COURIER_AUTH_MODES.finish);
    if (!orderId) {
      throw new functions.https.HttpsError('invalid-argument', 'orderId required');
    }
    if (leg !== 'pickup' && leg !== 'return') {
      throw new functions.https.HttpsError('invalid-argument', 'leg must be pickup or return');
    }

    // F4 (audit 2026-10-16): o'qish → tekshiruv → yozuv BITTA tranzaksiyada —
    // parallel ikki chaqiruv yoki oradagi bekor qilish natijani buzmaydi.
    // Xabar faqat o'tish HAQIQATAN shu chaqiruvda bo'lganda ketadi.
    const ref = db.collection('carpet_wash_orders').doc(orderId);
    const arrivedField = leg === 'pickup' ? 'pickupArrivedAt' : 'returnArrivedAt';
    const outcome = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) {
        throw new functions.https.HttpsError('not-found', 'order not found');
      }
      const cur = snap.data() || {};
      const status = String(cur.status || '');
      if (leg === 'pickup') {
        if (status !== 'pickup_in_delivery') {
          throw new functions.https.HttpsError('failed-precondition', 'not pickup_in_delivery');
        }
        if (String(cur.pickupCourierId || '') !== courierId) {
          throw new functions.https.HttpsError('permission-denied', 'Not your pickup task');
        }
      } else {
        if (status !== 'return_in_delivery') {
          throw new functions.https.HttpsError('failed-precondition', 'not return_in_delivery');
        }
        if (String(cur.returnCourierId || '') !== courierId) {
          throw new functions.https.HttpsError('permission-denied', 'Not your return task');
        }
      }
      if (cur[arrivedField]) return { idempotent: true, od: cur };
      t.update(ref, {
        [arrivedField]: admin.firestore.FieldValue.serverTimestamp(),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      return { idempotent: false, od: cur };
    });
    if (outcome.idempotent) {
      return { ok: true, idempotent: true, orderId, leg };
    }
    const od = outcome.od;

    try {
      await notifyCourierArrivedToCustomer(String(od.customerPhone || ''), {
        orderId,
        module: 'carpet_wash',
        leg,
      });
    } catch (e) {
      console.error('courierMarkCarpetArrived notify:', e.message || e);
    }

    return { ok: true, orderId, leg };
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('courierMarkCarpetArrived:', e);
    const msg = e && e.message ? String(e.message) : 'courierMarkCarpetArrived failed';
    throw new functions.https.HttpsError('internal', msg);
  }
});

// ── Gilam: kuryer qadami va mijoz tasdig'i BIR XIL yadroni ishlatadi (D2/D7, 7-qoida) ──────────
// Tekshiruvlar kuryer chaqiruvidagi bilan aynan bir xil; xato kodlari o'zgarmagan.
function assertCarpetPickupReady(od, courierId) {
  if (String(od.status || '') !== 'pickup_in_delivery') {
    throw new functions.https.HttpsError('failed-precondition', 'not pickup_in_delivery');
  }
  if (String(od.pickupCourierId || '') !== courierId) {
    throw new functions.https.HttpsError('permission-denied', 'Not your pickup task');
  }
  if (!od.pickupArrivedAt) {
    throw new functions.https.HttpsError('failed-precondition', 'arrived first');
  }
}

function assertCarpetReturnReady(od, courierId) {
  if (String(od.status || '') !== 'return_in_delivery') {
    throw new functions.https.HttpsError('failed-precondition', 'not return_in_delivery');
  }
  if (String(od.returnCourierId || '') !== courierId) {
    throw new functions.https.HttpsError('permission-denied', 'Not your return task');
  }
  if (!od.returnArrivedAt) {
    throw new functions.https.HttpsError('failed-precondition', 'arrived first');
  }
}

/** `confirmStep` bo'sh — kuryer yo'li (eski yozuv); to'ldirilgan — mijoz tasdig'i (belgi o'chadi, iz qoladi). */
function carpetPickedUpWrite(t, ref, od, courierId, confirmStep) {
  t.update(ref, {
    status: 'picked_up',
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    ...customerConfirm.clearPatch(od),
    ...(confirmStep ? customerConfirm.confirmedPatch(confirmStep, courierId) : {}),
  });
}

async function carpetDeliveredCore(t, ref, od, orderId, courierId, confirmStep) {
  // D5: kuryer haqi = finalPrice'dan foiz (sozlama o'qish fazasida). Yakunlovchi
  // kuryer - qaytaruvchi (`returnCourierId`); olib ketgan kuryer haqi - ochiq savol.
  const payoutSettings = await courierTaskPayout.readSettingsInTx(t, db);
  const fields = courierTaskPayout.buildPayout('carpet', orderId, od.finalPrice, payoutSettings, courierId);
  t.update(ref, {
    status: 'completed',
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    ...customerConfirm.clearPatch(od),
    ...(confirmStep ? customerConfirm.confirmedPatch(confirmStep, courierId) : {}),
  });
  courierTaskPayout.writePayoutInTx(
    t, db, 'carpet', orderId, fields, admin.firestore.FieldValue.serverTimestamp());
  return fields;
}

customerConfirm.registerHandler('carpet', {
  collection: 'carpet_wash_orders',
  phoneField: 'customerPhone',
  customerPhoneOf: (od) => od.customerPhone,
  statusOf: (od) => String(od.status || ''),
  describe: (od, marker) => {
    if (marker.step === 'handover_pickup' && od.status === 'pickup_in_delivery') {
      return { key: 'confirm_carpet_pickup', params: {} };
    }
    if (marker.step === 'handover_return' && od.status === 'return_in_delivery') {
      return { key: 'confirm_carpet_return', params: {} };
    }
    return null;
  },
  confirm: async (t, { ref, id, od, marker, step }) => {
    const courierId = canonicalUid(String(marker.courierId || ''));
    if (step === 'handover_pickup') {
      assertCarpetPickupReady(od, courierId);
      carpetPickedUpWrite(t, ref, od, courierId, step);
      return { status: 'picked_up' };
    }
    assertCarpetReturnReady(od, courierId);
    const fields = await carpetDeliveredCore(t, ref, od, id, courierId, step);
    return { status: 'completed', after: () => courierTaskPayout.logPayout('carpet', id, fields) };
  },
});

/** Kuryer: gilam olib ketildi (pickup_in_delivery → picked_up). */
exports.courierMarkCarpetPickedUp = functions.https.onCall(async (data, context) => {
  try {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Login required');
    }
    const orderId = String(data.orderId || '').trim();
    const courierId = await assertCourierCaller(
      String(data.courierPhone || ''), context, COURIER_AUTH_MODES.finish);
    if (!orderId) {
      throw new functions.https.HttpsError('invalid-argument', 'orderId required');
    }

    const ref = db.collection('carpet_wash_orders').doc(orderId);
    const gated = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) {
        throw new functions.https.HttpsError('not-found', 'order not found');
      }
      const od = snap.data() || {};
      assertCarpetPickupReady(od, courierId);
      // Mijoz tasdig'i (D2/D7): yoqilgan bo'lsa kuryer o'zi yakunlay olmaydi.
      if (await customerConfirm.isGated('carpet', od.customerPhone)) {
        const rq = customerConfirm.requestInTx(t, ref, od, { step: 'handover_pickup', courierId });
        return { od, created: rq.created };
      }
      carpetPickedUpWrite(t, ref, od, courierId, '');
      return null;
    });
    if (gated) {
      await customerConfirm.afterRequest('carpet', orderId, 'handover_pickup', gated.od, {}, gated.created);
      return customerConfirm.awaitingResponse('handover_pickup');
    }
    return { ok: true, orderId };
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('courierMarkCarpetPickedUp:', e);
    const msg = e && e.message ? String(e.message) : 'courierMarkCarpetPickedUp failed';
    throw new functions.https.HttpsError('internal', msg);
  }
});

/** Kuryer: gilam qaytarish vazifasini olish (return_ready → return_in_delivery). */
exports.courierClaimCarpetReturn = functions.https.onCall(async (data, context) => {
  try {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Login required');
    }
    const orderId = String(data.orderId || '').trim();
    const courierId = await assertCourierCaller(String(data.courierPhone || ''), context);
    if (!orderId) {
      throw new functions.https.HttpsError('invalid-argument', 'orderId required');
    }

    const orderRef = db.collection('carpet_wash_orders').doc(orderId);
    await db.runTransaction(async (t) => {
      const snap = await t.get(orderRef);
      if (!snap.exists) {
        throw new functions.https.HttpsError('not-found', 'order not found');
      }
      const cur = snap.data() || {};
      const curStatus = String(cur.status || '');
      const existingCourier = String(cur.returnCourierId || '');

      if (curStatus === 'return_in_delivery' && existingCourier === courierId) {
        return;
      }
      if (curStatus !== 'return_ready') {
        throw new functions.https.HttpsError('failed-precondition', 'not return_ready');
      }
      if (existingCourier && existingCourier !== courierId) {
        throw new functions.https.HttpsError('failed-precondition', 'already claimed');
      }

      t.update(orderRef, {
        status: 'return_in_delivery',
        returnCourierId: courierId,
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
    });

    return { ok: true, orderId };
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('courierClaimCarpetReturn:', e);
    const msg = e && e.message ? String(e.message) : 'courierClaimCarpetReturn failed';
    throw new functions.https.HttpsError('internal', msg);
  }
});

/** Kuryer: gilam yetkazildi (return_in_delivery → completed). */
exports.courierMarkCarpetDelivered = functions.https.onCall(async (data, context) => {
  try {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Login required');
    }
    const orderId = String(data.orderId || '').trim();
    const courierId = await assertCourierCaller(
      String(data.courierPhone || ''), context, COURIER_AUTH_MODES.finish);
    if (!orderId) {
      throw new functions.https.HttpsError('invalid-argument', 'orderId required');
    }

    const ref = db.collection('carpet_wash_orders').doc(orderId);
    const out = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) {
        throw new functions.https.HttpsError('not-found', 'order not found');
      }
      const od = snap.data() || {};
      assertCarpetReturnReady(od, courierId);
      // Mijoz tasdig'i (D2/D7): yoqilgan bo'lsa kuryer o'zi yakunlay olmaydi.
      if (await customerConfirm.isGated('carpet', od.customerPhone)) {
        const rq = customerConfirm.requestInTx(t, ref, od, { step: 'handover_return', courierId });
        return { gated: true, od, created: rq.created };
      }
      return { gated: false, fields: await carpetDeliveredCore(t, ref, od, orderId, courierId, '') };
    });
    if (out.gated) {
      await customerConfirm.afterRequest('carpet', orderId, 'handover_return', out.od, {}, out.created);
      return customerConfirm.awaitingResponse('handover_return');
    }
    courierTaskPayout.logPayout('carpet', orderId, out.fields);
    return { ok: true, orderId, status: 'completed' };
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('courierMarkCarpetDelivered:', e);
    const msg = e && e.message ? String(e.message) : 'courierMarkCarpetDelivered failed';
    throw new functions.https.HttpsError('internal', msg);
  }
});

/** Битта жавобдаги гилам/сут вазифалари чегараси (техник ҳимоя, бизнес қоида эмас). */
const COURIER_SERVICE_TASKS_LIMIT = 200;

const tsMillisOrNull = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : null);
const strOrEmpty = (v) => (typeof v === 'string' ? v : '');

/**
 * Гилам/сут курьер экранлари учун умумий рўйхат йўли.
 *
 * Нега callable: `carpet_wash_orders` / `agro_pickup_orders` қоидаси фақат
 * staff ва мижозга ўқиш беради, `courier` эса `isStaff()`да йўқ
 * (D-SERVICE-4 / D-CLEAN-1, жонли 2026-10-06 дан) — capability курьернинг
 * тўғридан-тўғри рўйхат сўрови рад этилади. Қоида майдонларни кеса олмайди:
 * рўйхат очилса, ҳар бир курьер вазифани олмасданоқ ҲАММА мижознинг исми,
 * телефони, манзили ва изоҳини оларди (40-қоида).
 *
 * `spec.claimable` — олиш учун рўйхат: 'new' режим (claim callable'лари
 * билан бир хил), фақат `spec.preview` майдонлари. Акс ҳолда — ШУ курьер
 * олган вазифалар (`spec.mine`): 'finish' режим (тўхтатилган курьер ҳам
 * қўлидагини тугатади), тўлиқ иш майдонлари `spec.details`. Курьер ID —
 * фақат каноник шакл: claim/mark callable'лари ҳам уни қатъий
 * солиштиради, бошқа шаклдаги вазифа экранда кўринса-ю амал рад этилмасин.
 */
async function listCourierServiceTasks(collection, specs, data, context) {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Login required');
  }
  const caller = callerPhone(context);
  if (!/^\d{9,}$/.test(caller)) {
    throw new functions.https.HttpsError('permission-denied', 'Phone required');
  }
  const list = String((data && data.list) || '').trim();
  const spec = Object.prototype.hasOwnProperty.call(specs, list) ? specs[list] : null;
  if (!spec) {
    throw new functions.https.HttpsError('invalid-argument', 'Invalid list');
  }
  const courierId = await resolveAuthorizedCourierUid(
    caller, spec.claimable ? COURIER_AUTH_MODES.new : COURIER_AUTH_MODES.finish);

  const queries = spec.claimable
    ? [db.collection(collection).where('status', '==', spec.status)]
    : spec.mine.map(({ status, field }) => db.collection(collection)
      .where(field, '==', courierId)
      .where('status', '==', status));
  const snaps = await Promise.all(queries.map((q) => q.limit(COURIER_SERVICE_TASKS_LIMIT).get()));

  const tasks = [];
  for (const snap of snaps) {
    snap.forEach((doc) => {
      const od = doc.data() || {};
      const fields = spec.claimable ? spec.preview(od) : spec.details(od);
      tasks.push({ id: doc.id, ...fields, createdAtMs: tsMillisOrNull(od.createdAt) });
    });
  }
  tasks.sort((a, b) => (b.createdAtMs || 0) - (a.createdAtMs || 0));
  return {
    tasks,
    truncated: snaps.some((s) => s.size >= COURIER_SERVICE_TASKS_LIMIT),
  };
}

/**
 * «Етказилмади» кутиш ҳолати курьер рўйхатига (эга, 2026-10-31): курьер экрани «мижоз / админ жавобини
 * кутяпмиз» блокини кўрсатади. Белги йўқ — ҳеч нарса қўшилмайди (эски жавоб шакли ўзгармайди).
 */
function deliveryFailedProjection(moduleKey, od) {
  if (!deliveryFailedLib.isPending(moduleKey, od)) return {};
  const m = od.awaitingCustomerConfirm || {};
  return {
    deliveryFailedPending: true,
    deliveryFailedReason: strOrEmpty(m.failReason),
    deliveryFailedEscalateAtMs: tsMillisOrNull(m.escalateAt),
    deliveryFailedEscalated: od.deliveryFailedEscalatedAt != null,
  };
}

const carpetCountOf = (od) => {
  const n = Number(od.carpetCount);
  return Number.isFinite(n) ? n : 0;
};
const carpetPreview = (od) => ({ carpetCount: carpetCountOf(od) });

/**
 * `list`: 'pickup' — `pickup_ready`, 'return' — `return_ready` (олиш учун);
 * 'active' — шу курьер олган `pickup_in_delivery` / `return_in_delivery`.
 */
const CARPET_COURIER_LISTS = {
  pickup: { claimable: true, status: 'pickup_ready', preview: carpetPreview },
  return: { claimable: true, status: 'return_ready', preview: carpetPreview },
  active: {
    claimable: false,
    mine: [
      { status: 'pickup_in_delivery', field: 'pickupCourierId' },
      { status: 'return_in_delivery', field: 'returnCourierId' },
    ],
    details: (od) => ({
      status: strOrEmpty(od.status),
      carpetCount: carpetCountOf(od),
      pickupAddress: strOrEmpty(od.pickupAddress),
      customerName: strOrEmpty(od.customerName),
      customerPhone: strOrEmpty(od.customerPhone),
      pickupArrivedAtMs: tsMillisOrNull(od.pickupArrivedAt),
      returnArrivedAtMs: tsMillisOrNull(od.returnArrivedAt),
      ...deliveryFailedProjection('carpet', od),
    }),
  },
};

/**
 * Курьер: гилам вазифалари (`carpet_wash_courier_screen.dart`). Олишдан
 * олдин фақат id, гилам сони ва вақт; манзил, исм ва телефон — вазифани
 * олгандан кейин ('active'). Тест: functions/test/carpet_agro_courier_tasks_cf.test.js
 */
exports.courierListCarpetTasks = functions.https.onCall((data, context) =>
  listCourierServiceTasks('carpet_wash_orders', CARPET_COURIER_LISTS, data, context));

// ══════════════════════════════════════
// AGRO PICKUP — sut va boshqa mahsulot qabuli
// ══════════════════════════════════════

const AGRO_PICKUP_PRODUCT_TYPES = new Set(['milk']);

const AGRO_PICKUP_STATUSES = new Set([
  'new',
  'accepted',
  'pickup_in_delivery',
  'picked_up',
  'completed',
  'cancelled',
]);

async function loadAgroPickupOrderOrThrow(orderId) {
  const id = String(orderId || '').trim();
  if (!id) {
    throw new functions.https.HttpsError('invalid-argument', 'orderId required');
  }
  const snap = await db.collection('agro_pickup_orders').doc(id).get();
  if (!snap.exists) {
    throw new functions.https.HttpsError('not-found', 'order not found');
  }
  return { ref: snap.ref, data: snap.data() || {}, id };
}

/** Mijoz: agro qabul buyurtmasi (sut va h.k.). */
exports.placeAgroPickupOrder = functions.https.onCall(async (data, context) => {
  try {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Authentication required');
    }

    const idempotencyKey = String(data.idempotencyKey || '').trim();
    if (idempotencyKey) {
      const idemRef = db.collection('wallet_idempotency').doc('agro_' + idempotencyKey);
      const idemSnap = await idemRef.get();
      if (idemSnap.exists) {
        const prev = idemSnap.data() || {};
        return { ok: true, orderId: String(prev.orderId || ''), idempotent: true };
      }
    }

    const productType = String(data.productType || 'milk').trim();
    const literCount = Number(data.literCount);
    const pickupAddress = String(data.pickupAddress || '').trim();
    const note = String(data.note || '').trim();
    const { pickupLat, pickupLng } = parseOptionalGeoPoint(data);

    if (!AGRO_PICKUP_PRODUCT_TYPES.has(productType)) {
      throw new functions.https.HttpsError('invalid-argument', 'Invalid productType');
    }
    if (!Number.isFinite(literCount) || literCount < 1 || literCount > 500) {
      throw new functions.https.HttpsError('invalid-argument', 'literCount 1..500');
    }
    if (pickupAddress.length < 5) {
      throw new functions.https.HttpsError('invalid-argument', 'pickupAddress required');
    }

    const callerUid = canonicalUid(callerPhone(context));
    if (!callerUid || callerUid.length < 9) {
      throw new functions.https.HttpsError('permission-denied', 'Phone mismatch');
    }

    const uid9 = userUid(callerPhone(context));
    const uid12 = callerUid;
    let userRef = db.collection('users').doc(uid12);
    let userSnap = await userRef.get();
    if (!userSnap.exists && uid9 !== uid12) {
      userRef = db.collection('users').doc(uid9);
      userSnap = await userRef.get();
    }
    if (!userSnap.exists) {
      throw new functions.https.HttpsError('not-found', 'user not found');
    }

    const userData = userSnap.data() || {};
    const customerPhone = canonicalUid(String(userData.phone || callerPhone(context)));
    const customerName = String(userData.name || userData.fullName || '').trim();
    const customerId = userRef.id;

    const orderRef = db.collection('agro_pickup_orders').doc();
    const payload = {
      customerId,
      customerPhone,
      customerName,
      productType,
      pickupAddress,
      literCount,
      note,
      priceMode: 'admin',
      finalPrice: 0,
      status: 'new',
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    };
    if (Number.isFinite(pickupLat)) payload.pickupLat = pickupLat;
    if (Number.isFinite(pickupLng)) payload.pickupLng = pickupLng;
    Object.assign(payload, geoReportStamp(userData));

    return await createOrderIdempotent(orderRef, payload, idempotencyKey ? 'agro_' + idempotencyKey : '');
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('placeAgroPickupOrder:', e);
    const msg = e && e.message ? String(e.message) : 'placeAgroPickupOrder failed';
    throw new functions.https.HttpsError('internal', msg);
  }
});

/** Admin: agro qabul statusini o'zgartirish. */
/**
 * Admin ўтишлари. `accepted → picked_up` — админнинг қўлда йиғиш йўли
 * (курьерсиз) сақланади, лекин курьер вазифани олган бўлса
 * (`pickup_in_delivery`) админ уни устидан ёза олмайди — аввал get →
 * update транзакциясиз эди ва курьер билан пойга бўларди. Бекор — маҳсулот
 * олинмагунча.
 */
const AGRO_ADMIN_TRANSITIONS = {
  new: ['accepted', 'cancelled'],
  accepted: ['picked_up', 'cancelled'],
  // B1 (ega qarori 2026-10-16): kuryer yo'qolsa admin vazifani qaytarib oladi
  // (`accepted` - kuryerlar ro'yxatiga qaytadi); kuryer maydonlari tozalanadi, audit.
  pickup_in_delivery: ['cancelled', 'accepted'],
  picked_up: ['completed'],
};

exports.adminSetAgroPickupStatus = functions.https.onCall(async (data, context) => {
  try {
    const adminUid = await assertOpsAdmin(String(data.adminPhone || ''), context);
    const orderId = String(data.orderId || '').trim();
    const status = String(data.status || '').trim();
    const finalPriceRaw = data.finalPrice;

    if (!orderId) {
      throw new functions.https.HttpsError('invalid-argument', 'orderId required');
    }
    if (!AGRO_PICKUP_STATUSES.has(status)) {
      throw new functions.https.HttpsError('invalid-argument', 'Invalid status');
    }

    const ref = db.collection('agro_pickup_orders').doc(orderId);
    const payoutLog = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) {
        throw new functions.https.HttpsError('not-found', 'order not found');
      }
      const od = snap.data() || {};
      const cur = String(od.status || '');
      if (cur === status) return null;
      const allowed = AGRO_ADMIN_TRANSITIONS[cur] || [];
      if (!allowed.includes(status)) {
        console.warn(JSON.stringify({
          action: 'adminSetAgroPickupStatus', result: 'refused',
          errorCode: 'AGRO_TRANSITION_NOT_ALLOWED', orderId, from: cur, to: status,
          userId: adminUid,
        }));
        throw new functions.https.HttpsError(
            'failed-precondition', 'AGRO_TRANSITION_NOT_ALLOWED', { from: cur, to: status });
      }
      const patch = {
        status,
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      };
      if (finalPriceRaw != null && finalPriceRaw !== '') {
        const finalPrice = parseInt(String(finalPriceRaw), 10);
        if (Number.isFinite(finalPrice) && finalPrice >= 0) {
          patch.finalPrice = finalPrice;
        }
      }
      // B1: release (pickup_in_delivery -> accepted) - kuryer maydonlari tozalanadi + audit.
      if (cur === 'pickup_in_delivery' && status === 'accepted') {
        patch.pickupCourierId = '';
        patch.arrivedAt = admin.firestore.FieldValue.delete();
        t.set(db.collection('admin_audit').doc(), {
          kind: 'agro_task_release', actor: adminUid, target: orderId,
          from: cur, to: status, reason: String(data.reason || '').trim().slice(0, 300),
          detail: { releasedCourierId: String(od.pickupCourierId || '') },
          at: admin.firestore.FieldValue.serverTimestamp(),
        });
        console.log(JSON.stringify({
          action: 'adminSetAgroPickupStatus', result: 'released', orderId, from: cur, to: status,
          userId: adminUid,
        }));
      }
      // Mijoz tasdig'i kutilayotgan bo'lsa (D2/D7) holat o'zgargach belgi ma'nosiz: tozalanadi.
      Object.assign(patch, customerConfirm.clearPatch(od));
      // D5: yakunda narx ma'lum bo'ladi - kuryer olib ketgan bo'lsa, haq shu
      // qadamda (qayta) hisoblanadi: faqat baza o'zgargan yoki haq hali yo'q bo'lsa.
      // Haq alohida serverga xos hujjatda (vazifa hujjatida EMAS) - avval o'qiladi (o'qish
      // fazasi), keyin yoziladi.
      let fields = null;
      let prevPayout = null;
      if (status === 'completed' && od.pickupCourierId) {
        const base = patch.finalPrice !== undefined ? patch.finalPrice : od.finalPrice;
        const pSnap = await t.get(courierTaskPayout.payoutRef(db, 'agro', orderId));
        const pd = pSnap.exists ? (pSnap.data() || {}) : null;
        if (!pd || pd.payout == null || pd.base !== base) {
          const payoutSettings = await courierTaskPayout.readSettingsInTx(t, db);
          fields = courierTaskPayout.buildPayout(
              'agro', orderId, base, payoutSettings, String(od.pickupCourierId));
          if (pd) {
            prevPayout = {
              payout: pd.payout == null ? null : pd.payout,
              base: pd.base == null ? null : pd.base,
              bps: pd.bps == null ? null : pd.bps,
              version: pd.version == null ? null : pd.version,
              reason: pd.reason == null ? null : pd.reason,
            };
          }
        }
      }
      t.update(ref, patch);
      if (fields) {
        courierTaskPayout.writePayoutInTx(
          t, db, 'agro', orderId, fields, admin.firestore.FieldValue.serverTimestamp(), prevPayout);
      }
      return fields;
    });
    if (payoutLog) {
      courierTaskPayout.logPayout('agro', orderId, payoutLog, { step: 'admin_completed' });
    }
    return { ok: true, orderId, status };
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('adminSetAgroPickupStatus:', e);
    const msg = e && e.message ? String(e.message) : 'adminSetAgroPickupStatus failed';
    throw new functions.https.HttpsError('internal', msg);
  }
});

/** Kuryer: sut qabul vazifasini olish (accepted → pickup_in_delivery). */
exports.courierClaimAgroPickup = functions.https.onCall(async (data, context) => {
  try {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Login required');
    }
    const orderId = String(data.orderId || '').trim();
    const courierId = await assertCourierCaller(String(data.courierPhone || ''), context);
    if (!orderId) {
      throw new functions.https.HttpsError('invalid-argument', 'orderId required');
    }

    const orderRef = db.collection('agro_pickup_orders').doc(orderId);
    await db.runTransaction(async (t) => {
      const snap = await t.get(orderRef);
      if (!snap.exists) {
        throw new functions.https.HttpsError('not-found', 'order not found');
      }
      const cur = snap.data() || {};
      const curStatus = String(cur.status || '');
      const existingCourier = String(cur.pickupCourierId || '');

      if (curStatus === 'pickup_in_delivery' && existingCourier === courierId) {
        return;
      }
      if (curStatus !== 'accepted') {
        throw new functions.https.HttpsError('failed-precondition', 'not accepted');
      }
      if (existingCourier && existingCourier !== courierId) {
        throw new functions.https.HttpsError('failed-precondition', 'already claimed');
      }

      t.update(orderRef, {
        status: 'pickup_in_delivery',
        pickupCourierId: courierId,
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
    });

    return { ok: true, orderId };
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('courierClaimAgroPickup:', e);
    const msg = e && e.message ? String(e.message) : 'courierClaimAgroPickup failed';
    throw new functions.https.HttpsError('internal', msg);
  }
});

/** Kuryer: sut qabul manziliga etib keldi — qo'ng'iroqli xabar. */
exports.courierMarkAgroPickupArrived = functions.https.onCall(async (data, context) => {
  try {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Login required');
    }
    const orderId = String(data.orderId || '').trim();
    const courierId = await assertCourierCaller(
      String(data.courierPhone || ''), context, COURIER_AUTH_MODES.finish);
    if (!orderId) {
      throw new functions.https.HttpsError('invalid-argument', 'orderId required');
    }

    // F4 (audit 2026-10-16): tranzaksiya + xabar faqat haqiqiy o'tishda.
    const ref = db.collection('agro_pickup_orders').doc(orderId);
    const outcome = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) {
        throw new functions.https.HttpsError('not-found', 'order not found');
      }
      const cur = snap.data() || {};
      if (String(cur.status || '') !== 'pickup_in_delivery') {
        throw new functions.https.HttpsError('failed-precondition', 'not pickup_in_delivery');
      }
      if (String(cur.pickupCourierId || '') !== courierId) {
        throw new functions.https.HttpsError('permission-denied', 'Not your pickup task');
      }
      if (cur.arrivedAt) return { idempotent: true, od: cur };
      t.update(ref, {
        arrivedAt: admin.firestore.FieldValue.serverTimestamp(),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      return { idempotent: false, od: cur };
    });
    if (outcome.idempotent) {
      return { ok: true, idempotent: true, orderId };
    }
    const od = outcome.od;

    try {
      await notifyCourierArrivedToCustomer(String(od.customerPhone || ''), {
        orderId,
        module: 'agro_pickup',
        productType: String(od.productType || 'milk'),
      });
    } catch (e) {
      console.error('courierMarkAgroPickupArrived notify:', e.message || e);
    }

    return { ok: true, orderId };
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('courierMarkAgroPickupArrived:', e);
    const msg = e && e.message ? String(e.message) : 'courierMarkAgroPickupArrived failed';
    throw new functions.https.HttpsError('internal', msg);
  }
});

// ── Agro: kuryer qadami va mijoz tasdig'i BIR XIL yadroni ishlatadi (D2/D7, 7-qoida) ──────────
function assertAgroPickupReady(od, courierId) {
  if (String(od.status || '') !== 'pickup_in_delivery') {
    throw new functions.https.HttpsError('failed-precondition', 'not pickup_in_delivery');
  }
  if (String(od.pickupCourierId || '') !== courierId) {
    throw new functions.https.HttpsError('permission-denied', 'Not your pickup task');
  }
  if (!od.arrivedAt) {
    throw new functions.https.HttpsError('failed-precondition', 'arrived first');
  }
}

async function agroPickedUpCore(t, ref, od, orderId, courierId, confirmStep) {
  // D5: kuryerning oxirgi qadami. Narx (finalPrice) odatda admin yakunida
  // qo'yiladi - noma'lum bo'lsa `price_unknown`, `adminSetAgroPickupStatus`
  // 'completed' qadamida qayta hisoblanadi.
  const payoutSettings = await courierTaskPayout.readSettingsInTx(t, db);
  const fields = courierTaskPayout.buildPayout('agro', orderId, od.finalPrice, payoutSettings, courierId);
  t.update(ref, {
    status: 'picked_up',
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    ...customerConfirm.clearPatch(od),
    ...(confirmStep ? customerConfirm.confirmedPatch(confirmStep, courierId) : {}),
  });
  courierTaskPayout.writePayoutInTx(
    t, db, 'agro', orderId, fields, admin.firestore.FieldValue.serverTimestamp());
  return fields;
}

customerConfirm.registerHandler('agro', {
  collection: 'agro_pickup_orders',
  phoneField: 'customerPhone',
  customerPhoneOf: (od) => od.customerPhone,
  statusOf: (od) => String(od.status || ''),
  describe: (od, marker) => (marker.step === 'handover_pickup' && od.status === 'pickup_in_delivery'
    ? { key: 'confirm_agro_pickup', params: {} } : null),
  confirm: async (t, { ref, id, od, marker, step }) => {
    const courierId = canonicalUid(String(marker.courierId || ''));
    assertAgroPickupReady(od, courierId);
    const fields = await agroPickedUpCore(t, ref, od, id, courierId, step);
    return {
      status: 'picked_up',
      after: () => courierTaskPayout.logPayout('agro', id, fields, { step: 'customer_confirmed' }),
    };
  },
});

/** Kuryer: sut olib ketildi (pickup_in_delivery → picked_up). */
exports.courierMarkAgroPickedUp = functions.https.onCall(async (data, context) => {
  try {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Login required');
    }
    const orderId = String(data.orderId || '').trim();
    const courierId = await assertCourierCaller(
      String(data.courierPhone || ''), context, COURIER_AUTH_MODES.finish);
    if (!orderId) {
      throw new functions.https.HttpsError('invalid-argument', 'orderId required');
    }

    const ref = db.collection('agro_pickup_orders').doc(orderId);
    const out = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) {
        throw new functions.https.HttpsError('not-found', 'order not found');
      }
      const od = snap.data() || {};
      assertAgroPickupReady(od, courierId);
      // Mijoz tasdig'i (D2/D7): yoqilgan bo'lsa kuryer o'zi yakunlay olmaydi.
      if (await customerConfirm.isGated('agro', od.customerPhone)) {
        const rq = customerConfirm.requestInTx(t, ref, od, { step: 'handover_pickup', courierId });
        return { gated: true, od, created: rq.created };
      }
      return { gated: false, fields: await agroPickedUpCore(t, ref, od, orderId, courierId, '') };
    });
    if (out.gated) {
      await customerConfirm.afterRequest('agro', orderId, 'handover_pickup', out.od, {}, out.created);
      return customerConfirm.awaitingResponse('handover_pickup');
    }
    courierTaskPayout.logPayout('agro', orderId, out.fields, { step: 'courier_picked_up' });
    return { ok: true, orderId, status: 'picked_up' };
  } catch (e) {
    if (e instanceof functions.https.HttpsError) throw e;
    console.error('courierMarkAgroPickedUp:', e);
    const msg = e && e.message ? String(e.message) : 'courierMarkAgroPickedUp failed';
    throw new functions.https.HttpsError('internal', msg);
  }
});

const agroLitersOf = (od) => {
  const n = Number(od.literCount);
  return Number.isFinite(n) ? n : 0;
};

/**
 * `list`: 'pickup' — `accepted` (олиш учун); 'active' — ФАҚАТ шу курьер
 * олган `pickup_in_delivery`. Аввал экран ҲАММА `pickup_in_delivery`
 * вазифаларни оқим қилиб, бегонасини клиентда яширарди.
 */
const AGRO_COURIER_LISTS = {
  pickup: {
    claimable: true,
    status: 'accepted',
    preview: (od) => ({ productType: strOrEmpty(od.productType), literCount: agroLitersOf(od) }),
  },
  active: {
    claimable: false,
    mine: [{ status: 'pickup_in_delivery', field: 'pickupCourierId' }],
    details: (od) => ({
      status: strOrEmpty(od.status),
      productType: strOrEmpty(od.productType),
      literCount: agroLitersOf(od),
      pickupAddress: strOrEmpty(od.pickupAddress),
      customerName: strOrEmpty(od.customerName),
      customerPhone: strOrEmpty(od.customerPhone),
      note: strOrEmpty(od.note),
      arrivedAtMs: tsMillisOrNull(od.arrivedAt),
      ...deliveryFailedProjection('agro', od),
    }),
  },
};

/**
 * Курьер: сут қабул вазифалари (`agro_pickup_courier_screen.dart`). Олишдан
 * олдин фақат id, маҳсулот, литр ва вақт; манзил, исм, телефон ва изоҳ —
 * вазифани олгандан кейин ('active'). Тест: functions/test/carpet_agro_courier_tasks_cf.test.js
 */
exports.courierListAgroTasks = functions.https.onCall((data, context) =>
  listCourierServiceTasks('agro_pickup_orders', AGRO_COURIER_LISTS, data, context));

// «Етказилмади» — нон/бозор, гилам, сут, йиғиш (эга қарорлари 2026-10-31; delivery_failed.js):
// курьер хабари → мижоз тасдиғи/рад → муддатдан кейин сотувчи (нон) ёки админ қарори.
// Бекор қилиш ядроси, гилам/сут release қирралари — шу ердаги ЯГОНА манбалардан (7-қоида).
// Ресторан йўли (restaurant_orders.js) ўзгармайди.
/** Сут: курьер вазифасини навбатга қайтариш қирраси (`adminSetAgroPickupStatus` B1 билан бир хил). */
const AGRO_RELEASE_EDGE = Object.freeze({ to: 'accepted', courierField: 'pickupCourierId', arrivedField: 'arrivedAt' });
deliveryFailedLib.attachDeliveryFailed(exports, {
  functions, db, admin, callerPhone, canonicalUid, notifyUserInApp, customerConfirm, COURIER_AUTH_MODES,
  get courierAuth() { return courierAuth; },
  prepareOrderCancelInTx, commitOrderCancelInTx,
  carpetReleaseEdges: CARPET_RELEASE_EDGES, agroReleaseEdge: AGRO_RELEASE_EDGE,
});

// --- Telegram Wallet Bot (Phase 0) -----------------------------
const { attachTelegramWalletBot } = require('./telegram_wallet_bot');
attachTelegramWalletBot(exports, {
  functions,
  db,
  admin,
  settlementLedger,
  requireCallerRoles,
  canonicalUid,
  notifyUserInApp,
  isIdentifiedUser,
  assertNotDeviceTrustLimited,
  // Telefon tasdig'i (ega 2026-12-06): «контакт улашиш» → phoneVerified; pul yechish darvozasi.
  phoneGate,
  // Moliya himoyasi (ega 2026-12-07): ko'rib chiqish auditida haqiqiy rol; ikkinchi tasdiq.
  requireCallerRole,
  maybeRequestFinanceApproval,
  registerFinanceApprovalKind,
});

// --- Analytics daily pipeline (Monitoring Center Dashboard) ---
const { attachAnalyticsPipeline } = require('./analytics_pipeline');
attachAnalyticsPipeline(exports, {
  functions,
  db,
  admin,
  requireCallerRoles,
});

// --- Anonymous Session + Account Merge (1-bosqich: data model & merge) ---
const { attachAnonSessionMerge } = require('./anon_session_merge');
attachAnonSessionMerge(exports, {
  functions,
  db,
  admin,
  canonicalUid,
  requireCallerRoles,
});

// --- Рағбат дастурлари (эга 2026-11-02): аёллар / машина — AVA дўкони учун, алоҳида incentiveBalance ---
attachIncentives(exports, {
  functions, db, admin, callerPhone, canonicalUid, requireCallerRoles, repricePlatformOrderFromCatalog,
  // Telefon tasdig'i darvozasi (claimIncentive), ega 2026-12-06.
  phoneGate,
});

// --- AVA official IG / Facebook / YouTube / Telegram clip publish ---
const { attachTvSocialPublish } = require('./tv_social_publish');
attachTvSocialPublish(exports, {
  functions,
  db,
  admin,
  requireCallerRoles,
  // Play havolasi bitta manbadan — podpisga ham shu qo'shiladi.
  playUrl: AVA_PLAY_URL,
  // Sotuvchi Telegram kanali posti: do'konning doimiy /s/<publicId> havolasi (seller_tg_channel.js).
  publicBase: AVA_PUBLIC_BASE,
  // Махфийлик 2-қисм (эга 2026-12-15): яратилишда `ownerUid` муҳри.
  privacyOwner,
});

// ═══ Бош экран callable'лари — Европа нусхаси `<ном>Eu` (эга 2026-12-15, 3-тўлқин B) ═══
// ЭНГ ОХИРИДА қолсин: Америка экспортлари (supermarket, holiday, car_insurance, incentives, customer_confirm,
// splash_ads) юқорида уланган бўлиши керак. Рўйхат ва сабаб — home_callables_eu.js.
require('./home_callables_eu').attachHomeCallablesEu(exports, { functions });
// ═══ /Бош экран callable'лари ═══
