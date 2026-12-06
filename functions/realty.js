'use strict';

const crypto = require('crypto');
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)

const { encode: geohashEncode } = require('./geo_hash');
const moderationModes = require('./moderation_modes');
const {
  isValidIdemKey, idemDocId, idemMatches, storageBucketsFor,
  checkImageUrls, countActiveFromDocs, ownAdsImageObjectOf,
} = require('./realty_guards');
// Ихтиёрий қўшимча майдонлар (эга 2026-11-19): тур, сотих, таъмир, валюта…
const {
  parseRealtyExtras, extrasForCreate, extrasForUpdate, MAX_IMAGES,
} = require('./realty_fields');
// Объект сонлари — `settings/app` (админ панел); код фақат бошланғич ва чегара.
const {
  freeLimitFrom, packageSizesFrom, parseCounts, CountsError,
} = require('./realty_settings');

/**
 * «Кўчмас мулк Кластери» — сервер томони (1-босқич).
 *
 * Нега callable: эълон матнини клиент ёзиши мумкин эди, лекин учта нарса
 * серверда ҳал бўлиши шарт —
 *   1) бепул ОДДИЙ лимити (`settings/app.realtyFreeLimit`, бошланғич 2) — клиент саноғига
 *      ишониб бўлмайди;
 *   2) ҳудуд тамғаси — 2026-10-11 дан (эга, D-GEO-11) УЙНИНГ ЎЗ тумани:
 *      илова пиндан аниқлаб таклиф қилади, эга тасдиқлайди/ўзгартиради;
 *      сервер `geo_districts`да борлигини текширади (`propertyGeoStamp` =
 *      Аҳоли бозоридаги `marketAdGeoStamp`), бўлмаса — эганинг тумани.
 *      Қолдиқ хавф: туманни атайлаб нотўғри танлаш мумкин (чегаралар
 *      маълумоти йўқ — D-GEO-13, А вариант);
 *   3) муддат (`expiresAt`) ва статус — тўлов босқичи қўшилганда айнан
 *      шу ерда ҳисобланади.
 *
 * Шунинг учун `firestore.rules`'да `realty_listings` клиент томонидан
 * `create` қилинмайди (`ev_charging_stations` билан бир хил қоида).
 */
function attachRealty(exports, deps) {
  const {
    functions, db, admin, callerPhone, canonicalUid, ownerGeoStamp,
    assertAdmin, notifyUserInApp, settlementLedger,
  } = deps;
  // Ихтиёрий: эски чақирувчиларда йўқ бўлса — аввалгидек эганинг тумани.
  const propertyGeoStamp = deps.propertyGeoStamp
    || ((uid) => ownerGeoStamp(uid));

  /**
   * Ҳамён ечими учун ledger кўзгуси (ҳамён аудити Y-1). Аввал бу ердаги
   * харидлар фақат `bonusBalance`ни камайтирарди, passenger_credit эса
   * камаймасди → ledger текширадиган ечиш/settlement сарфланган пулни
   * яна ишлатишга йўл берарди. READ фазасида чақирилади (ёзувдан олдин);
   * калит серверда ясалади — мижоз калитини бошқа CF орқали банд қилиб
   * кўзгуни ўчириш мумкин бўлмасин.
   */
  async function prepareWalletDebit(t, uid, opId) {
    const ctx = await settlementLedger.prepareBonusInTx(
        t, db, uid, { idempotencyKey: `realty_${opId}` });
    if (ctx.jExists) throw fail('aborted', 'ledger_key_conflict');
    return ctx;
  }

  /** Бепул ОДДИЙ эълон қанча кун кўринади. */
  const PLAIN_EXPIRY_DAYS = 30;

  /**
   * Профессионал пакетдаги объект ўрнининг юқори чегараси (эга қарори,
   * 2026-10-02).
   *
   * НЕГА ЧЕГАРА БОР: `countActiveListings` банд ўринларни САНАШ учун
   * ҳужжатларни ўқийди, шунинг учун сўров чексиз бўлмайди. Аввал у 50
   * та билан чекланган эди ва 50 тадан катта пакетда лимит УМУМАН
   * ишламасди: `used` 50 дан ошмагани учун «used < limit» доим рост
   * бўлиб, 150 объектли пакет эгаси чексиз эълон жойлай оларди.
   * Энди саноқ чегараси пакетнинг юқори чегарасидан битта катта, яъни
   * «лимит тўлдими?» саволи ҳар доим тўғри жавоб олади.
   */
  const MAX_PRO_OBJECTS = 200;

  /**
   * Янги эълон яратишда фақат бепул ОДДИЙ бўлади. РЕКЛАМА ва СРОЧНО —
   * мавжуд объектга `purchaseRealtyTier` орқали сотиб олинади, чунки
   * концепцияда бир уй учта эълон эмас, битта ёзув (6-бўлим).
   */
  const PURCHASABLE_TIERS = ['plain'];

  /** Пуллик даражалар ва уларнинг муддат вариантлари (концепция, 2-бўлим). */
  const PAID_DURATIONS = {
    promo: [7, 15, 30],
    urgent: [3, 7, 15],
  };

  /**
   * `settings/app.realtyPricing` топилмаса ишлатиладиган бошланғич
   * нархлар. СРОЧНО РЕКЛАМАдан қиммат — концепциянинг талаби.
   * Ҳақиқий нархларни эга админ панелдан белгилайди.
   */
  const REALTY_PRICING_DEFAULT = {
    promo: { 7: 20000, 15: 35000, 30: 60000 },
    urgent: { 3: 25000, 7: 45000, 15: 80000 },
  };

  const ts = () => admin.firestore.FieldValue.serverTimestamp();

  function fail(code, reason, details) {
    return new functions.https.HttpsError(code, reason, {
      reason, ...(details || {}),
    });
  }

  function requireUid(context) {
    if (!context || !context.auth) {
      throw fail('unauthenticated', 'auth_required');
    }
    const uid = canonicalUid(callerPhone(context));
    if (!uid || uid.length < 9) {
      throw fail('permission-denied', 'phone_required');
    }
    return uid;
  }

  /**
   * `settings/app` — БИТТА ЧАҚИРУВДА БИР МАРТА ўқилади.
   *
   * Аввал ҳар бир созлама ўз сўровини юборар эди: `getRealtyPricing`
   * иккита даража × учта муддат учун ҳужжатни 6 МАРТА ўқир,
   * `getRealtyPackagePricing` 2 марта ўқир эди. Энди чақирувчи
   * маълумотни бир марта олиб, ҳелперларга узатади.
   *
   * ⚠️ Натижа модул даражасида КЕШЛАНМАЙДИ: Cloud Functions
   * нусхалари қайта ишлатилади, шунинг учун кеш админ панелдан
   * ўзгартирилган нархни эскисига қотириб қўйган бўларди.
   */
  async function appDoc() {
    try {
      const snap = await db.collection('settings').doc('app').get();
      return snap.data() || {};
    } catch (e) {
      console.error('realty.appDoc', e.message || e);
      return {};
    }
  }

  /** `settings/app` дан битта майдон — бўлмаса `fallback`. */
  function appSetting(app, field, fallback) {
    const v = (app || {})[field];
    return v === undefined || v === null ? fallback : v;
  }

  /**
   * ОЧИҚ ҳужжатдаги тахминий нуқта.
   *
   * Аввал бу geohash4 катакчасининг маркази эди (≈20 км). Лекин
   * битта тумандаги ҳамма объект БИТТА нуқтага тушиб қолар, харитада
   * бир дона пин кўринарди. Энди ҳар бир объект ўз нуқтасини олади:
   * аниқ координата [JITTER_METERS] радиусида тасодифий силкитилади.
   *
   * НЕГА ХАВФСИЗ: силкитиш БИР МАРТА, объект яратилганда ҳисобланади
   * ва ўзгармайди. Агар у ҳар ўқишда қайта ҳисобланса, бир нечта
   * қийматнинг ўртачаси аниқ нуқтани очиб қўйган бўларди.
   * Координата 3 хонагача яхлитланади (≈110 м тўр).
   */
  const JITTER_METERS = 1200;

  function jitteredPoint(lat, lng) {
    const angle = Math.random() * 2 * Math.PI;
    // `sqrt` — доира бўйлаб текис тақсимот (акс ҳолда марказга зичланади).
    const dist = Math.sqrt(Math.random()) * JITTER_METERS;
    const dLat = (dist * Math.cos(angle)) / 111320;
    const dLng = (dist * Math.sin(angle))
      / (111320 * Math.cos((lat * Math.PI) / 180) || 1);
    const round3 = (v) => Number(v.toFixed(3));
    return { lat: round3(lat + dLat), lng: round3(lng + dLng) };
  }

  function optionalInt(v, min, max) {
    if (v === undefined || v === null || v === '') return null;
    const n = Math.round(Number(v));
    if (!Number.isFinite(n) || n < min || n > max) return null;
    return n;
  }

  function optionalNum(v, min, max) {
    if (v === undefined || v === null || v === '') return null;
    const n = Number(v);
    if (!Number.isFinite(n) || n < min || n > max) return null;
    return n;
  }

  /**
   * Эганинг очиқ ҳужжатдаги калити.
   *
   * НЕГА телефон эмас: очиқ ҳужжатда `ownerId` (телефон рақами) турса,
   * харидор пакет сотиб олмасдан ҳам базадан эганинг рақамини ўқиб
   * олган бўларди — ахборот пакетининг маъноси қолмасди. Шунинг учун
   * очиқ ҳужжатда фақат тасодифий калит, телефон эса ёпиқ
   * `private/detail` ҳужжатида.
   *
   * Калит бир марта яратилади ва `users/{uid}.realtyOwnerKey` да
   * сақланади — эга ўз объектларини шу калит бўйича топади.
   *
   * [user] — аллақачон ўқилган `users/{uid}` маълумоти. Берилса
   * ҳужжат ҚАЙТА ўқилмайди: битта чақирувда калит, профессионал пакет
   * ва эга исми — учаласи ҳам шу бир ҳужжатда.
   */
  async function ensureOwnerKey(uid, user) {
    const known = user
      ? String(user.realtyOwnerKey || '').trim()
      : '';
    if (known) return known;

    // Калит ТРАНЗАКЦИЯДА яратилади (2026-10-18): аввал «ўқи → ёз» эди —
    // эганинг БИРИНЧИ иккита параллел чақируви ҳар бири ўз калитини ёзиб,
    // бири иккинчисини босиб кетарди ва объект саноқдан/эгасидан узилиб қоларди.
    const userRef = db.collection('users').doc(uid);
    const key = crypto.randomBytes(12).toString('hex');
    return db.runTransaction(async (t) => {
      const snap = await t.get(userRef);
      const existing = String((snap.data() || {}).realtyOwnerKey || '').trim();
      if (existing) return existing;
      t.set(userRef, { realtyOwnerKey: key }, { merge: true });
      return key;
    });
  }

  /**
   * Эгалик текшируви — `ownerKey` бўйича, телефон бўйича эмас.
   *
   * Шу туфайли ЖАМОА АККАУНТИ ўз-ўзидан ишлайди (концепция, 5-бўлим):
   * компаниянинг бир неча ходими битта `realtyOwnerKey` ни улашади,
   * шунинг учун ҳар бири компания объектларини таҳрирлай олади.
   */
  async function assertOwner(listingId, uid) {
    const [listing, myKey] = await Promise.all([
      db.collection('realty_listings').doc(listingId).get(),
      ensureOwnerKey(uid),
    ]);
    const key = String((listing.data() || {}).ownerKey || '');
    if (!listing.exists || !key || key !== myKey) {
      throw fail('permission-denied', 'not_owner');
    }
    return listing.data() || {};
  }

  /**
   * Эганинг ҳозир кўриниб турган объектлари сони — ДАРАЖАДАН ҚАТЪИ
   * НАЗАР (ОДДИЙ, РЕКЛАМА ва СРОЧНО бирга).
   *
   * НЕГА ДАРАЖА САНАЛМАЙДИ (эга қарори, 2026-10-02): аввал фақат
   * `tier == 'plain'` ёзувлар саналар эди ва бу бепул лимитда тешик
   * қолдирар эди — иккита объекти бор фуқаро биттасига РЕКЛАМА олса,
   * ОДДИЙ саноғи 1 га тушиб, учинчи объектни қўя олар эди. Натижада
   * реклама амал қилаётган вақтда бепул 2 та эмас, 3 та объект турар
   * эди. Лимит объект ЎРНИ ҳақида: кўтарилган эълон ҳам битта
   * объектнинг ўзи, шунинг учун ўринни барибир эгаллайди.
   *
   * Чегара [MAX_PRO_OBJECTS] + 1: аниқ сон иловада «Банд ўрин: 12 / 25»
   * деб кўрсатилади, шунинг учун агрегат эмас, ҳақиқий саноқ керак.
   * Битта қўшимча ҳужжат — «лимитдан ошдими?» саволига жавоб беради.
   *
   * Блокланган ва муддати тугаганлар саналмайди: улар лентада
   * кўринмайди, демак ўринни ҳам эгалламайди.
   */
  async function countActiveListings(ownerKey) {
    const snap = await activeListingsQuery(ownerKey).get();
    return countActiveFromDocs(snap.docs, Date.now());
  }

  /** Эганинг объектлари сўрови — `countActiveListings` ва транзакция учун битта. */
  function activeListingsQuery(ownerKey) {
    return db.collection('realty_listings')
      .where('ownerKey', '==', ownerKey)
      .limit(MAX_PRO_OBJECTS + 1);
  }

  /**
   * Идемпотентлик ёзуви (`wallet_idempotency`): калит фойдаланувчига
   * боғланади. Калит яроқсиз бўлса — хато (аввал бўш бўлмаса бўлди эди).
   */
  function idemRefFor(scope, uid, key) {
    if (!isValidIdemKey(key)) throw fail('invalid-argument', 'idem_required');
    return db.collection('wallet_idempotency').doc(idemDocId(scope, uid, key));
  }

  /**
   * Ёзув аллақачон бор: ўша фойдаланувчи ва ШУ ЎЗ сўрови бўлса — сақланган
   * натижа (такрорий чақирув пулни/ўринни яна еймайди); акс ҳолда калит
   * тўқнашуви.
   */
  function replayIdem(stored, uid, fingerprint) {
    if (!idemMatches(stored, uid, fingerprint)) {
      throw fail('failed-precondition', 'idem_conflict');
    }
    return (stored || {}).result || { ok: true, duplicate: true };
  }

  /** Расм URL'лари учун рухсат этилган bucket'лар. */
  function imageBuckets() {
    let configured = '';
    try { configured = (admin.app().options || {}).storageBucket || ''; } catch (_) {}
    return storageBucketsFor(
      process.env.GCLOUD_PROJECT || process.env.GCP_PROJECT || '', configured);
  }

  /**
   * Эълон майдонларини текшириб, тозалаб қайтаради.
   *
   * ЯРАТИШ ва ТАҲРИРЛАШ учун битта жой: аввал бу текширувлар иккита
   * чақирувда сўзма-сўз такрорланар эди, яъни чегарани (масалан матн
   * узунлигини) биттасида ўзгартириб, иккинчисини эсдан чиқариш
   * мумкин эди. Фарқ қиладиган нарсалар — даража, статус, муддат ва
   * нуқта силкитиши — чақирувчиларнинг ўзида қолади.
   */
  function parseListingInput(d, {
    addressFallback = '', uid = '', allowedImages = [], currentPropertyType = null,
  } = {}) {
    const title = String(d.title || '').trim().slice(0, 120);
    if (title.length < 3) throw fail('invalid-argument', 'title_required');
    const text = String(d.text || '').trim().slice(0, 2000);
    if (text.length < 3) throw fail('invalid-argument', 'text_required');

    // ─── Харитага боғлаш — мажбурий (концепция, 7-бўлим) ───
    const lat = Number(d.lat);
    const lng = Number(d.lng);
    if (!Number.isFinite(lat) || !Number.isFinite(lng)
        || lat < -90 || lat > 90 || lng < -180 || lng > 180
        || (lat === 0 && lng === 0)) {
      throw fail('invalid-argument', 'location_required');
    }

    // ─── Матнли манзил — мажбурий (эга қарори, 2026-09-29) ───
    // Харитадаги нуқта очиқ ҳужжатда ТАХМИНИЙ (≈1.2 км силкитилган),
    // шунинг учун у матнли манзилнинг ўрнини боса олмайди: харидор
    // пакетни очгач кўча ва уй рақамини кўриши керак. Таҳрирда ҳам
    // талаб қилинади — акс ҳолда эга эълонни жойлагач манзилни
    // ўчириб, текин «тизер» қилиб қўя оларди.
    //
    // D-REALTY-ADDR (эга қарори 2026-10-08): манзил энди ЁПИҚ ҳужжатда.
    // Эски илова таҳрирда манзилни очиқ ҳужжатдан тўлдирар эди — у ерда
    // энди йўқ, шунинг учун бўш келса ЁПИҚ ҳужжатдаги эскиси сақланади
    // ([addressFallback]); ўчириб «тизер» қилиш барибир мумкин эмас.
    let addressText = String(d.addressText || '').trim();
    if (addressText.length < 5) addressText = String(addressFallback || '').trim();
    if (addressText.length < 5) {
      throw fail('invalid-argument', 'address_required');
    }

    // Ихтиёрий РАҚАМЛИ нарх — хабарноманинг нарх фильтри учун (8-қоида:
    // бутун сўм). Ижарада — ойига, сотувда — умумий. `priceText` (матн)
    // кўрсатиш учун аввалгидек қолади.
    const priceAmountRaw = d.priceAmount;
    let priceAmount = null;
    if (priceAmountRaw !== undefined && priceAmountRaw !== null && priceAmountRaw !== '') {
      const n = Number(priceAmountRaw);
      if (!Number.isInteger(n) || n < 1 || n > 1e12) {
        throw fail('invalid-argument', 'price_invalid');
      }
      priceAmount = n;
    }

    // Расмлар — фақат ўз Storage'имиздаги `ads/{эга}/…` (2026-10-18). Таҳрирда
    // эълонда аллақачон турган URL'лар ўз ҳолича қолади (эски ёзувлар).
    const images = checkImageUrls(d.imageUrls, {
      uid,
      canon: canonicalUid,
      buckets: imageBuckets(),
      allowed: allowedImages,
      max: MAX_IMAGES,
    });
    if (images.invalid) throw fail('invalid-argument', 'image_invalid');

    const deal = d.deal === 'rent' ? 'rent' : 'sale';
    // Қўшимча майдонлар — ҳаммаси ихтиёрий; калит келмаса таҳрирда
    // эски қиймат тегилмайди (эски APK). Нотўғриси — диагностик код.
    const ex = parseRealtyExtras(d, { deal, currentPropertyType });
    if (ex.error) throw fail('invalid-argument', ex.error);
    const landBase = new Set(ex.clearBase);

    return {
      deal,
      title,
      text,
      lat,
      lng,
      addressText: addressText.slice(0, 300),
      priceText: String(d.priceText || '').trim().slice(0, 80),
      priceAmount,
      // AVA риэлторлик хизматининг рақами ЁЗУВГА КЎЧИРИЛМАЙДИ (эга
      // қарори, 2026-10-02). Аввал у ҳар бир эълоннинг ёпиқ ҳужжатига
      // нусхаланар эди: `settings/app.realtyAgentPhone` ўзгарса, эски
      // эълонлар эски — балки аллақачон ишламайдиган — рақам билан
      // қолиб кетарди. Энди ёзувда фақат ТАНЛОВ сақланади, рақамнинг
      // ўзи кўрсатиш пайтида созламадан ўқилади.
      contactMode: d.contactMode === 'ava_agent' ? 'ava_agent' : 'owner',
      imageUrls: images.urls,
      // Ер участкасида хона/қават маъносиз — тозаланади (realty_fields).
      rooms: landBase.has('rooms') ? null : optionalInt(d.rooms, 1, 99),
      floor: landBase.has('floor') ? null : optionalInt(d.floor, -5, 200),
      totalFloors: landBase.has('totalFloors')
        ? null : optionalInt(d.totalFloors, 1, 200),
      areaM2: optionalNum(d.areaM2, 1, 100000),
      extras: ex.values,
    };
  }

  /**
   * ЁПИҚ `private/detail` ҳужжати — аниқ нуқта ва эганинг рақами.
   *
   * Яратиш ва таҳрирлашда бир хил бўлиши шарт: бу ҳужжат пейволлнинг
   * ўзи, шунинг учун иккита жойда алоҳида йиғилса, биттасида майдон
   * қолиб кетиши хавфи бор.
   */
  function detailDoc(uid, lat, lng, { agentPhone = '', addressText = '' } = {}) {
    return {
      ownerId: uid,
      lat,
      lng,
      ownerPhone: uid,
      // Кўча ва уй рақами — ПУЛЛИК ахборот (эга қарори 2026-10-08):
      // аввал очиқ ҳужжатда эди ва пакетсиз кўринарди.
      ...(addressText ? { addressText } : {}),
      // ⚠️ ВАҚТИНЧА (2026-10-02): рақам ёзувда САҚЛАНМАСЛИГИ керак —
      // эга қарори шу, ва янги илова уни барибир ўқимайди, жорий
      // рақамни `settings/app` дан олади. Лекин Play'да ТУРГАН илова
      // версияси уни айнан шу ердан ўқийди: ёзмай қўйсак, «AVA
      // риэлтор» усули танланган эълонда эски иловадаги харидор
      // агентлик рақами ўрнига ЭГАНИНГ рақамини терган бўларди —
      // ҳолбуки эга айнан ўзига қўнғироқ келмасин деб ўша усулни
      // танлаган. Шунинг учун янги илова версияси Play'да жонли
      // бўлгунча ёзиб турамиз; кейин шу иккита қатор олиб ташланади.
      ...(agentPhone ? { agentPhone } : {}),
      updatedAt: ts(),
    };
  }

  /**
   * МАНЗИЛ ФАҚАТ ЁПИҚДА — feature flag (`settings/app.realtyAddressPrivateOnly`,
   * эга қарори 2026-10-08: кўча/уй пакетдан кейин).
   *
   * Нега флаг: Play'даги эски илова манзилни фақат ОЧИҚ ҳужжатдан ўқийди.
   * Флагсиз ёқилса, эски иловада пакет сотиб олган харидор кўча/уйни
   * умуман кўрмай қоларди (26-қоида). Шунинг учун тартиб: янги илова
   * тарқалади → эга флагни `true` қилади → `tools/realty_move_address.js`
   * эски ёзувлардан очиқ манзилни олиб ташлайди. Стандарт — `false`
   * (аввалги хатти-ҳаракат: манзил иккала ҳужжатда).
   */
  function addressPrivateOnly(app) {
    return appSetting(app, 'realtyAddressPrivateOnly', false) === true;
  }

  /** `settings/app.realtyAgentPhone` — фақат рақамлар. */
  function agentPhoneFrom(app, contactMode) {
    if (contactMode !== 'ava_agent') return '';
    return String(appSetting(app, 'realtyAgentPhone', '')).replace(/\D/g, '');
  }

  /** Mijoz: янги объект (координата МАЖБУРИЙ). */
  exports.submitRealtyListing = functions.https.onCall(async (data, context) => {
    const uid = requireUid(context);
    const d = data || {};

    const tier = String(d.tier || 'plain');
    if (!PURCHASABLE_TIERS.includes(tier)) {
      // РЕКЛАМА/СРОЧНО — 2-босқич (ҳамёндан тўлов билан).
      throw fail('failed-precondition', 'tier_not_available');
    }

    const f = parseListingInput(d, { uid });

    // ИДЕМПОТЕНТЛИК (2026-10-18): клиент калитни юборарди, лекин сервер уни
    // ишлатмасди — тармоқ узилганда қайта босилса иккинчи эълон яратиларди
    // ва бепул лимит (2) ўз дубликати билан тўларди. Энди такрорий чақирув
    // аввал яратилган эълоннинг натижасини қайтаради. Калит бўлмаса
    // (жуда эски илова) — аввалгидек, идемпотентликсиз.
    const idemKey = String(d.idempotencyKey || '').trim();
    const idemRef = idemKey ? idemRefFor('realty_submit', uid, idemKey) : null;
    if (idemRef) {
      const seen = await idemRef.get();
      if (seen.exists) return replayIdem(seen.data(), uid, 'submit');
    }

    // `users/{uid}` БИР МАРТА ўқилади: калит, профессионал пакет ва
    // эга исми — учаласи шу ҳужжатда. Аввал ҳар бири ўз сўровини
    // юборар эди.
    const user = (await db.collection('users').doc(uid).get()).data() || {};
    const ownerKey = await ensureOwnerKey(uid, user);
    const pro = activeProPlan(user);
    const app = await appDoc();
    // Профессионал пакет бор бўлса лимит ўша пакетники, бепул лимит эмас
    // (концепция, 5-бўлим: риэлтор кўп объект жойлайди). Бепул лимит —
    // `settings/app.realtyFreeLimit` (админ панел; бошланғич 2). Саноқ ва
    // ёзув — БИР транзакцияда (қаранг пастда).
    const limit = pro ? pro.objects : freeLimitFrom(app);

    const ownerName = (String(d.ownerName || '').trim()
      || String(user.name || '').trim()).slice(0, 80);

    const autoApprove = moderationModes.isModeAuto(app, 'realty'); // yo'q = AVTO (moderation_modes.js)
    // Уйнинг ўз тумани (D-GEO-11); юборилмаса/номаълум — эганинг тумани.
    const geo = await propertyGeoStamp(uid, d);
    const expiresAt = admin.firestore.Timestamp.fromDate(
      new Date(Date.now() + PLAIN_EXPIRY_DAYS * 24 * 60 * 60 * 1000),
    );

    // Аниқ нуқта ўрнига силкитилган нуқта — бу ОЧИҚ ҳужжатга тушади.
    const cell = jitteredPoint(f.lat, f.lng);

    const ref = db.collection('realty_listings').doc();

    // ─── ОЧИҚ ҳужжат: тавсиф, тахминий ҳудуд ───
    const listingDoc = {
      ownerKey,
      ownerName: ownerName || 'Фойдаланувчи',
      deal: f.deal,
      tier,
      title: f.title,
      text: f.text,
      priceText: f.priceText,
      // Манзил доим ёпиқ `private/detail`да. Очиқ ҳужжатга фақат ўтиш
      // даврида (қаранг: `addressPrivateOnly`) — Play'даги эски илова
      // манзилни фақат шу ердан ўқийди.
      ...(addressPrivateOnly(app) ? {} : { addressText: f.addressText }),
      ...(f.priceAmount === null ? {} : { priceAmount: f.priceAmount }),
      ...(f.rooms === null ? {} : { rooms: f.rooms }),
      ...(f.floor === null ? {} : { floor: f.floor }),
      ...(f.totalFloors === null ? {} : { totalFloors: f.totalFloors }),
      ...(f.areaM2 === null ? {} : { areaM2: f.areaM2 }),
      // Қўшимча майдонлар — фақат тўлдирилганлари (эга 2026-11-19).
      ...extrasForCreate(f.extras),
      imageUrls: f.imageUrls,
      areaLat: cell.lat,
      areaLng: cell.lng,
      geohash4: geohashEncode(f.lat, f.lng, 4),
      contactMode: f.contactMode,
      hasAgent: f.contactMode === 'ava_agent',
      avagramClipId: '',
      adClipId: '',
      status: autoApprove ? 'active' : 'pending',
      ...geo,
      // `views` ва `searchTokens` ЁЗИЛМАЙДИ (2026-10-02): биринчисини
      // ҳеч ким оширмас ва кўрсатмас эди, иккинчисини эса биронта
      // сўров ишлатмайди — лентадаги ва харитадаги қидирув юкланган
      // эълонлар ичидан клиентда филтрлайди, глобал қидирув эса
      // алоҳида `search_index` коллекциясида. 40 тагача токен ҳар бир
      // лента ўқишида беҳуда узатилар эди.
      tierUntil: null,
      expiresAt,
      createdAt: ts(),
      updatedAt: ts(),
      ...(autoApprove
        ? { moderatedAt: ts(), moderatedBy: 'auto', autoApproved: true }
        : {}),
    };

    // ─── ЁПИҚ ҳужжат: айнан шу иккови пуллик ахборот ───
    const detailPayload = detailDoc(uid, f.lat, f.lng, {
      agentPhone: agentPhoneFrom(app, f.contactMode),
      addressText: f.addressText,
    });

    // ЛИМИТ ПОЙГАСИ (2026-10-18): аввал саноқ транзакциядан ТАШҚАРИДА эди
    // («ўқи → текшир → ёз»), икки параллел юборишда иккови ҳам лимитдан
    // ўтиб кетарди. Энди саноқ ва ёзув битта транзакцияда: фақат биттаси
    // ютади. Саноқ даражадан қатъи назар — кўтарилган эълон ҳам ўринни
    // эгаллайди (қаранг: `countActiveListings`).
    return db.runTransaction(async (t) => {
      if (idemRef) {
        const seen = await t.get(idemRef);
        if (seen.exists) return replayIdem(seen.data(), uid, 'submit');
      }
      const snap = await t.get(activeListingsQuery(ownerKey));
      const used = countActiveFromDocs(snap.docs, Date.now());
      if (used >= limit) {
        throw fail('resource-exhausted', 'free_limit_reached', {
          limit, pro: pro !== null,
        });
      }
      const res = {
        ok: true,
        listingId: ref.id,
        status: autoApprove ? 'active' : 'pending',
        freeLeft: Math.max(0, limit - used - 1),
      };
      t.set(ref, listingDoc);
      t.set(ref.collection('private').doc('detail'), detailPayload);
      if (idemRef) {
        t.set(idemRef, {
          type: 'submitRealtyListing', uid, fp: 'submit', result: res,
          createdAt: ts(),
        });
      }
      return res;
    });
  });

  /**
   * Mijoz: ўз объектини таҳрирлаш.
   *
   * Кўчмас мулкда нарх тушиши — одатий ҳол, шунинг учун таҳрир мажбурий
   * восита: усиз эга эълонни ўчириб, қайта яратишга мажбур бўлади ва
   * бепул лимитдаги ўрнини йўқотади.
   *
   * Фақат whitelist майдонлар ўзгаради. `tier`, `ownerId`, `expiresAt`
   * ва статус БУ ЕРДАН ўзгармайди — улар тўлов ва модерация ишлари.
   * Координата ўзгарса `geohash4` қайта ҳисобланади.
   */
  exports.updateRealtyListing = functions.https.onCall(async (data, context) => {
    const uid = requireUid(context);
    const d = data || {};
    const listingId = String(d.listingId || '').trim();
    if (!listingId) throw fail('invalid-argument', 'listing_required');

    const ref = db.collection('realty_listings').doc(listingId);
    const snap = await ref.get();
    if (!snap.exists) throw fail('not-found', 'listing_not_found');
    const current = snap.data() || {};
    await assertOwner(listingId, uid);

    // Нуқта ўзгармаган бўлса ЭСКИ силкитиш сақланади. Ҳар таҳрирда
    // қайта силкитилса, бир неча қийматнинг ўртачаси аниқ жойни очиб
    // қўйган бўларди.
    const prevDetail = await ref.collection('private').doc('detail').get();
    const prev = prevDetail.data() || {};

    // Манзил бўш келса — ёпиқ ҳужжатдаги (ёки эски ёзувда очиқдаги)
    // аввалги манзил сақланади (эски илова версиялари учун).
    const f = parseListingInput(d, {
      addressFallback: String(prev.addressText || current.addressText || ''),
      uid,
      allowedImages: Array.isArray(current.imageUrls) ? current.imageUrls : [],
      currentPropertyType: typeof current.propertyType === 'string'
        ? current.propertyType : null,
    });

    // Модерация ёқиқ бўлса, таҳрирланган эълон қайта текширувга тушади —
    // акс ҳолда тасдиқдан ўтган матнни кейин алмаштириб юбориш мумкин эди.
    const app = await appDoc();
    const autoApprove = moderationModes.isModeAuto(app, 'realty'); // yo'q = AVTO (moderation_modes.js)
    const nextStatus = current.status === 'blocked'
      ? 'blocked'
      : (autoApprove ? 'active' : 'pending');

    const samePoint = Number(prev.lat) === f.lat && Number(prev.lng) === f.lng;
    const cell = (samePoint
        && Number.isFinite(Number(current.areaLat))
        && Number.isFinite(Number(current.areaLng)))
      ? { lat: Number(current.areaLat), lng: Number(current.areaLng) }
      : jitteredPoint(f.lat, f.lng);

    // Туман фақат янги илова юборганда ўзгаради (эски версия юбормайди —
    // аввалги тамға сақланади).
    const newGeo = String((d && d.districtId) || '').trim()
      ? await propertyGeoStamp(uid, d)
      : null;

    const del = admin.firestore.FieldValue.delete();
    await ref.update({
      ...(newGeo && newGeo.districtId
        ? {
            districtId: newGeo.districtId,
            ...(newGeo.regionId ? { regionId: newGeo.regionId } : {}),
          }
        : {}),
      deal: f.deal,
      title: f.title,
      text: f.text,
      priceText: f.priceText,
      // Ўтиш даври тугагач (флаг ёқилгач) очиқ манзил таҳрирда
      // тозаланади; ундан олдин эски илова учун аввалгидек ёзилади.
      addressText: addressPrivateOnly(app) ? del : f.addressText,
      priceAmount: f.priceAmount === null ? del : f.priceAmount,
      // Бўш қолдирилган майдон ЎЧИРИЛАДИ — акс ҳолда эски қиймат
      // («3 хона») таҳрирдан кейин ҳам ёзувда қолиб кетарди.
      rooms: f.rooms === null ? del : f.rooms,
      floor: f.floor === null ? del : f.floor,
      totalFloors: f.totalFloors === null ? del : f.totalFloors,
      areaM2: f.areaM2 === null ? del : f.areaM2,
      // Қўшимча майдонлар: келган калит ёзилади/ўчирилади, келмагани
      // (эски APK) тегилмайди.
      ...extrasForUpdate(f.extras, del),
      imageUrls: f.imageUrls,
      // Очиқ ҳужжатда фақат тахминий марказ (қаранг: `jitteredPoint`).
      areaLat: cell.lat,
      areaLng: cell.lng,
      geohash4: geohashEncode(f.lat, f.lng, 4),
      contactMode: f.contactMode,
      hasAgent: f.contactMode === 'ava_agent',
      // Эски ёзувлардаги `searchTokens` ва `views` таҳрирда
      // тозаланади — уларни ҳеч ким ўқимайди (қаранг:
      // `submitRealtyListing`).
      searchTokens: admin.firestore.FieldValue.delete(),
      views: admin.firestore.FieldValue.delete(),
      status: nextStatus,
      editedAt: ts(),
      updatedAt: ts(),
    });

    // `merge: false` — мурожаат усули «эга»га ўзгарса, ёпиқ ҳужжатдаги
    // эски `agentPhone` ҳам шу ерда йўқолади.
    await ref.collection('private').doc('detail').set(
      detailDoc(uid, f.lat, f.lng, {
        agentPhone: agentPhoneFrom(app, f.contactMode),
        addressText: f.addressText,
      }),
      { merge: false },
    );

    return { ok: true, listingId, status: nextStatus };
  });

  /** Mijoz: ўз объектини ўчириш («сотилди» ёки хато киритилган). */
  exports.deleteRealtyListing = functions.https.onCall(async (data, context) => {
    const uid = requireUid(context);
    const listingId = String((data || {}).listingId || '').trim();
    if (!listingId) throw fail('invalid-argument', 'listing_required');

    const ref = db.collection('realty_listings').doc(listingId);
    const snap = await ref.get();
    if (!snap.exists) throw fail('not-found', 'listing_not_found');
    await assertOwner(listingId, uid);
    const imageUrls = Array.isArray((snap.data() || {}).imageUrls) ? snap.data().imageUrls : [];
    await deleteListingDeep(ref);
    // Расмлар Storage'дан (эга 2026-12-03): best-effort, ФАҚАТ ўз bucket'имиз ва эганинг `ads/{uid}/…` папкаси.
    // Хато эълон ўчиришини бузмайди (ҳужжат аллақачон ўчган) — фақат логга.
    const images = await deleteOwnImages(imageUrls, uid);
    console.log(JSON.stringify({
      module: 'realty', action: 'deleteRealtyListing', listingId, result: 'deleted',
      imagesDeleted: images.deleted, imagesFailed: images.failed, imagesSkipped: images.skipped,
    }));
    return { ok: true };
  });

  /** Эълон расмларини ўчириш (best-effort). Тестда `deps.deleteStorageObject` алмаштирилади. */
  async function deleteOwnImages(urls, uid) {
    const buckets = imageBuckets();
    const del = deps.deleteStorageObject
      || ((o) => admin.storage().bucket(o.bucket).file(o.path).delete({ ignoreNotFound: true }));
    let deleted = 0;
    let failed = 0;
    let skipped = 0;
    for (const u of [...new Set(urls)].slice(0, MAX_IMAGES * 2)) {
      const o = ownAdsImageObjectOf(u, uid, canonicalUid, buckets);
      if (!o) { skipped += 1; continue; }
      try {
        await del(o);
        deleted += 1;
      } catch (e) {
        failed += 1;
        console.error(JSON.stringify({
          module: 'realty', action: 'deleteRealtyListingImage', result: 'error',
          errorCode: 'REALTY_IMAGE_DELETE_FAILED', message: String((e && e.message) || e).slice(0, 160),
        }));
      }
    }
    return { deleted, failed, skipped };
  }

  /**
   * Ёзувни ёпиқ ҳужжати билан бирга ўчиради.
   *
   * Firestore'да ҳужжат ўчирилса ички коллекцияси ЎЧМАЙДИ — эътибор
   * берилмаса, `private/detail` (телефон ва аниқ координата) базада
   * етим бўлиб қолаверарди.
   */
  async function deleteListingDeep(ref) {
    const subs = await ref.collection('private').listDocuments();
    await Promise.all(subs.map((doc) => doc.delete()));
    await ref.delete();
  }

  // ─── 2-босқич: пуллик РЕКЛАМА ва СРОЧНО ───────────────────────

  /**
   * Нарх: `settings/app.realtyPricing.{tier}.{days}`, бўлмаса default.
   * [app] — `appDoc()` натижаси (сўров юбормайди).
   */
  function realtyPriceFor(app, tier, days) {
    const fallback = (REALTY_PRICING_DEFAULT[tier] || {})[days] || 0;
    const map = (app || {}).realtyPricing;
    const tierMap = map && typeof map === 'object' ? map[tier] : null;
    if (tierMap && typeof tierMap === 'object'
        && tierMap[String(days)] != null) {
      const v = Number(tierMap[String(days)]);
      if (Number.isFinite(v) && v >= 0) return Math.round(v);
    }
    return fallback;
  }

  /**
   * Мавжуд объектга РЕКЛАМА ёки СРОЧНО сотиб олиш (ва узайтириш).
   *
   * Тўлов AVA ҳамёнидан (`users/{uid}.bonusBalance`), `publishTvAd`
   * билан бир хил нақш: идемпотентлик калити, баланс текшируви, дебит
   * ва ёзув янгиланиши — ҳаммаси битта транзакцияда.
   *
   * МУДДАТ ҲИСОБИ (эга қарори, 2026-10-02): пуллик даража муддати —
   * объектнинг УМРИ. Муддат тугаса эълон ОДДИЙга ҚАЙТМАЙДИ, бутунлай
   * ўчади — концепциянинг 9-бўлими сўзма-сўз шундай.
   *
   * Шунинг учун `expiresAt` айнан `tierUntil` га тенг қўйилади, яъни
   * объектда ягона муддат бўлади: иловадаги «Қолди: N кун», муддат
   * огоҳлантириши ва тозалаш иши — учаласи бир хил санани кўради.
   *
   * ⚠️ БУНИНГ НАРХИ: 28 куни қолган ОДДИЙ эълонга 3 кунлик СРОЧНО
   * олинса, объект 3 кундан кейин ўчади — қолган 28 кун сақланмайди.
   * Эга буни билиб танлади: ўчишидан бир кун олдин огоҳлантириш
   * юборилади (`realtyExpiryWarning`) ва у «Менинг объектларим»га
   * олиб боради, у ердан муддат узайтирилади. Қарор ўзгарса бу
   * қаторни `Math.max(curExpires, tierUntilMs)` га қайтариш кифоя.
   */
  exports.purchaseRealtyTier = functions.https.onCall(
    async (data, context) => {
      const uid = requireUid(context);
      const d = data || {};

      const listingId = String(d.listingId || '').trim();
      if (!listingId) throw fail('invalid-argument', 'listing_required');

      const tier = String(d.tier || '');
      if (!Object.keys(PAID_DURATIONS).includes(tier)) {
        throw fail('invalid-argument', 'bad_tier');
      }
      const days = parseInt(String(d.durationDays || 0), 10);
      if (!PAID_DURATIONS[tier].includes(days)) {
        throw fail('invalid-argument', 'bad_duration');
      }
      // Калит фойдаланувчига ВА сўровга боғланади (қаранг: `purchaseRealtyPackage`).
      const fp = `tier:${listingId}:${tier}:${days}`;
      const idemRef = idemRefFor('realty_tier', uid, String(d.idempotencyKey || '').trim());
      const existingIdem = await idemRef.get();
      if (existingIdem.exists) return replayIdem(existingIdem.data(), uid, fp);

      // Эгалик транзакциядан ТАШҚАРИДА текширилади: телефон ёпиқ
      // ҳужжатда, уни транзакция ичида ўқиш керак эмас.
      await assertOwner(listingId, uid);

      const price = realtyPriceFor(await appDoc(), tier, days);
      const listingRef = db.collection('realty_listings').doc(listingId);
      const userRef = db.collection('users').doc(uid);
      const durationMs = days * 24 * 60 * 60 * 1000;
      const ledgerOpId = db.collection('realty_listings').doc().id;

      try {
        return await db.runTransaction(async (t) => {
          const idemSnap = await t.get(idemRef);
          if (idemSnap.exists) return replayIdem(idemSnap.data(), uid, fp);

          const snap = await t.get(listingRef);
          if (!snap.exists) throw fail('not-found', 'listing_not_found');
          const cur = snap.data() || {};
          if (cur.status === 'blocked') {
            throw fail('failed-precondition', 'listing_blocked');
          }

          if (price > 0) {
            const userSnap = await t.get(userRef);
            if (!userSnap.exists) throw fail('not-found', 'user_not_found');
            const balance = (userSnap.data() || {}).bonusBalance || 0;
            if (balance < price) {
              throw fail('failed-precondition', 'insufficient_balance', {
                price, balance,
              });
            }
            const bonusCtx = await prepareWalletDebit(t, userRef.id, ledgerOpId);
            // Ягона ёзиш йўли (W-1): журнал + bonusBalance (increment, update) + wallet_ledger.
            settlementLedger.walletPost(t, bonusCtx, {
              delta: -price,
              kind: 'realty_tier_purchase',
              refType: 'realty_listing',
              refId: listingId,
              meta: { tier, days },
              postedBy: uid,
              postedRole: 'client',
              userWrite: 'update',
              walletLedgerType: 'realty_tier_purchase',
              walletAmount: price,
              walletLedger: {
                debitCredit: 'debit',
                note: `Кўчмас мулк (${tier}) — ${days} кун`,
                refType: 'realty_listing',
                refId: listingId,
              },
            });
          }

          // Худди шу даража ҳали амал қилаётган бўлса — устига қўшилади,
          // акс ҳолда ҳозирдан бошланади (`renewTvAd` билан бир хил).
          const curUntil = cur.tierUntil && cur.tierUntil.toMillis
            ? cur.tierUntil.toMillis() : 0;
          const base = (cur.tier === tier && curUntil > Date.now())
            ? curUntil : Date.now();
          let tierUntilMs = base + durationMs;

          // ТЎЛАНГАН кун куймайди. Бепул ОДДИЙ кунлар объект умрини
          // узайтирмайди (эга қарори — қаранг: юқоридаги МУДДАТ
          // ҲИСОБИ), лекин пул тўланган кун бошқа гап: СРОЧНО'нинг 10
          // куни қолганда 7 кунлик РЕКЛАМА олинса, муддат 7 кунга
          // ҚИСҚАРИБ, 3 кун куйиб кетарди. Шунинг учун амалдаги пуллик
          // муддат пастки чегара бўлиб қолади.
          const curPaidUntil =
            (cur.tier === 'promo' || cur.tier === 'urgent') ? curUntil : 0;
          if (curPaidUntil > tierUntilMs) tierUntilMs = curPaidUntil;

          // Ягона муддат: пуллик даража тугаган кун — объект ўчадиган
          // кун (қаранг: юқоридаги МУДДАТ ҲИСОБИ).
          t.update(listingRef, {
            tier,
            tierUntil: admin.firestore.Timestamp.fromMillis(tierUntilMs),
            expiresAt: admin.firestore.Timestamp.fromMillis(tierUntilMs),
            expiryWarnedAt: admin.firestore.FieldValue.delete(),
            updatedAt: admin.firestore.FieldValue.serverTimestamp(),
          });

          const res = {
            ok: true,
            listingId,
            tier,
            durationDays: days,
            price,
            tierUntil: tierUntilMs,
          };
          t.set(idemRef, {
            type: 'purchaseRealtyTier',
            uid,
            fp,
            result: res,
            createdAt: admin.firestore.FieldValue.serverTimestamp(),
          });
          return res;
        });
      } catch (e) {
        if (e instanceof functions.https.HttpsError) throw e;
        console.error('purchaseRealtyTier', e);
        throw fail('internal', 'purchase_failed');
      }
    });

  /**
   * Нархлар жадвали — илова тариф варағида кўрсатиш учун.
   *
   * Созлама БИР МАРТА ўқилади: аввал ҳар бир (даража × муддат) жуфти
   * учун алоҳида сўров кетиб, битта чақирувда ҳужжат 6 марта ўқилар
   * эди.
   */
  exports.getRealtyPricing = functions.https.onCall(async () => {
    const app = await appDoc();
    const out = {};
    for (const tier of Object.keys(PAID_DURATIONS)) {
      out[tier] = {};
      for (const days of PAID_DURATIONS[tier]) {
        out[tier][String(days)] = realtyPriceFor(app, tier, days);
      }
    }
    return { pricing: out };
  });

  // ─── 3-босқич: ахборот пакети ─────────────────────────────────
  // Концепциянинг 4-бўлими: AVA уй сотилгани учун комиссия олмайди,
  // объектлар ҳақидаги АХБОРОТ хизмати учун ҳақ олади. Пакет — шунча
  // объектнинг аниқ маълумотини очиш ҳуқуқи.

  // Пакет ўлчамлари — `settings/app.realtyPackagePricing` калитлари
  // (админ панел; бошланғич «5 объект ёки 10 объект» — `packageSizesFrom`).

  const PACKAGE_PRICING_DEFAULT = { 5: 30000, 10: 50000 };

  /** [app] — `appDoc()` натижаси (сўров юбормайди). */
  function packagePriceFor(app, size) {
    const fallback = PACKAGE_PRICING_DEFAULT[size] || 0;
    const map = (app || {}).realtyPackagePricing;
    if (map && typeof map === 'object' && map[String(size)] != null) {
      const v = Number(map[String(size)]);
      if (Number.isFinite(v) && v >= 0) return Math.round(v);
    }
    return fallback;
  }

  /** Ахборот пакети — ҳамёндан тўлов, `realtyUnlocksLeft` га қўшилади. */
  exports.purchaseRealtyPackage = functions.https.onCall(
    async (data, context) => {
      const uid = requireUid(context);
      const d = data || {};

      const app = await appDoc();
      const size = parseInt(String(d.size || 0), 10);
      if (!packageSizesFrom(app).includes(size)) {
        throw fail('invalid-argument', 'bad_package_size');
      }
      // Калит фойдаланувчига ВА ўлчамга боғланади (2026-10-18): бошқа
      // фойдаланувчи ёки бошқа ўлчам билан бир хил калит натижани
      // қайтармайди, тўқнашув деб рад этилади.
      const fp = `size:${size}`;
      const idemRef = idemRefFor('realty_pkg', uid, String(d.idempotencyKey || '').trim());
      const existingIdem = await idemRef.get();
      if (existingIdem.exists) return replayIdem(existingIdem.data(), uid, fp);
      const price = packagePriceFor(app, size);
      const userRef = db.collection('users').doc(uid);
      const ledgerOpId = db.collection('realty_listings').doc().id;

      try {
        return await db.runTransaction(async (t) => {
          const idemSnap = await t.get(idemRef);
          if (idemSnap.exists) return replayIdem(idemSnap.data(), uid, fp);
          const userSnap = await t.get(userRef);
          if (!userSnap.exists) throw fail('not-found', 'user_not_found');
          const u = userSnap.data() || {};

          if (price > 0) {
            const balance = u.bonusBalance || 0;
            if (balance < price) {
              throw fail('failed-precondition', 'insufficient_balance', {
                price, balance,
              });
            }
            const bonusCtx = await prepareWalletDebit(t, userRef.id, ledgerOpId);
            // Ягона ёзиш йўли (W-1).
            settlementLedger.walletPost(t, bonusCtx, {
              delta: -price,
              kind: 'realty_package_purchase',
              refType: 'realty_package',
              refId: `${size}`,
              meta: { size },
              postedBy: uid,
              postedRole: 'client',
              userWrite: 'update',
              walletLedgerType: 'realty_package_purchase',
              walletAmount: price,
              walletLedger: {
                debitCredit: 'debit',
                note: `Кўчмас мулк ахборот пакети — ${size} объект`,
                refType: 'realty_package',
                refId: `${size}`,
              },
            });
          }

          // Қолган ўринлар устига қўшилади — эски пакет куймайди.
          t.set(userRef, {
            realtyUnlocksLeft:
              admin.firestore.FieldValue.increment(size),
            realtyPackageAt: admin.firestore.FieldValue.serverTimestamp(),
          }, { merge: true });

          const left = Number(u.realtyUnlocksLeft || 0) + size;
          const res = { ok: true, size, price, unlocksLeft: left };
          t.set(idemRef, {
            type: 'purchaseRealtyPackage',
            uid,
            fp,
            result: res,
            createdAt: admin.firestore.FieldValue.serverTimestamp(),
          });
          return res;
        });
      } catch (e) {
        if (e instanceof functions.https.HttpsError) throw e;
        console.error('purchaseRealtyPackage', e);
        throw fail('internal', 'purchase_failed');
      }
    });

  /**
   * Битта объектнинг аниқ маълумотини очиш — пакетдан 1 ўрин ейди.
   *
   * Очилгач `users/{uid}/realty_unlocked/{listingId}` ҳужжати яратилади;
   * `firestore.rules` айнан шу ҳужжат борлигига қараб ёпиқ
   * `private/detail` ни ўқишга рухсат беради. Такрор очишда ўрин
   * ЕЙИЛМАЙДИ — бир марта тўланган объект доим очиқ қолади.
   *
   * ПУЛЛИК ЎРИН БЕҲУДА КЕТМАСЛИГИ УЧУН учта текширув (2026-10-02):
   *   • блокланган эълон — очилмайди: харидор кўрмайдиган объектга
   *     тўлаган бўларди;
   *   • муддати тугаган эълон — очилмайди: у кейинги тозалашда
   *     базадан ўчади;
   *   • ўз эълони — ўрин ЕЙИЛМАЙДИ: қоида эгага барибир рухсат
   *     беради (`realtyListingIsMine`), демак очишнинг ҳожати йўқ.
   */
  exports.unlockRealtyListing = functions.https.onCall(
    async (data, context) => {
      const uid = requireUid(context);
      const listingId = String((data || {}).listingId || '').trim();
      if (!listingId) throw fail('invalid-argument', 'listing_required');

      const listingRef = db.collection('realty_listings').doc(listingId);
      const listingSnap = await listingRef.get();
      if (!listingSnap.exists) throw fail('not-found', 'listing_not_found');
      const listing = listingSnap.data() || {};

      if (listing.status === 'blocked') {
        throw fail('failed-precondition', 'listing_blocked');
      }
      const expiresMs = listing.expiresAt && listing.expiresAt.toMillis
        ? listing.expiresAt.toMillis() : 0;
      if (expiresMs && expiresMs <= Date.now()) {
        throw fail('failed-precondition', 'listing_expired');
      }

      const userRef = db.collection('users').doc(uid);
      const unlockRef = userRef.collection('realty_unlocked').doc(listingId);

      // Ўз эълони — транзакциядан ташқарида жавоб берамиз, ҳеч нима
      // ёзилмайди.
      const myKey = await ensureOwnerKey(uid);
      if (myKey && String(listing.ownerKey || '') === myKey) {
        const me = await userRef.get();
        return {
          ok: true,
          alreadyUnlocked: true,
          own: true,
          unlocksLeft: Number((me.data() || {}).realtyUnlocksLeft || 0),
        };
      }

      return db.runTransaction(async (t) => {
        const existing = await t.get(unlockRef);
        if (existing.exists) {
          const u = await t.get(userRef);
          return {
            ok: true,
            alreadyUnlocked: true,
            unlocksLeft: Number((u.data() || {}).realtyUnlocksLeft || 0),
          };
        }
        const userSnap = await t.get(userRef);
        const left = Number((userSnap.data() || {}).realtyUnlocksLeft || 0);
        if (left <= 0) throw fail('failed-precondition', 'no_unlocks_left');

        t.update(userRef, {
          realtyUnlocksLeft: admin.firestore.FieldValue.increment(-1),
        });
        t.set(unlockRef, {
          listingId,
          unlockedAt: admin.firestore.FieldValue.serverTimestamp(),
        });
        return { ok: true, alreadyUnlocked: false, unlocksLeft: left - 1 };
      });
    });

  /** Пакет нархлари — илова варағида кўрсатиш учун. */
  exports.getRealtyPackagePricing = functions.https.onCall(async () => {
    const app = await appDoc();
    const out = {};
    for (const size of packageSizesFrom(app)) {
      out[String(size)] = packagePriceFor(app, size);
    }
    return { pricing: out };
  });

  // ─── 4-босқич: риэлторлик компанияси ──────────────────────────
  // Концепциянинг 5-бўлими: объектлар биттадан киритилади ва ҳар бири
  // харитага боғланади — бу қоида ЎЗГАРМАЙДИ. Лекин компанияга шу
  // ишни тезлаштирадиган воситалар берилади.

  /**
   * Профессионал пакет режалари. Админ `settings/app.realtyProPlans`
   * орқали алмаштиради: [{id, objects, days, price}].
   */
  const PRO_PLANS_DEFAULT = [
    { id: 'pro_25', objects: 25, days: 30, price: 250000 },
    { id: 'pro_60', objects: 60, days: 30, price: 500000 },
    { id: 'pro_150', objects: 150, days: 90, price: 1200000 },
  ];

  /** [app] — `appDoc()` натижаси (сўров юбормайди). */
  function proPlans(app) {
    try {
      const raw = (app || {}).realtyProPlans;
      if (Array.isArray(raw) && raw.length) {
        const parsed = raw
          .map((p) => ({
            id: String((p || {}).id || '').trim(),
            // Админ панелдаги хато (масалан иккита ноль) лимитни
            // ишдан чиқармасин — саноқ чегарасидан ошмайди.
            objects: Math.min(
              MAX_PRO_OBJECTS,
              Math.round(Number((p || {}).objects) || 0),
            ),
            days: Math.round(Number((p || {}).days) || 0),
            price: Math.round(Number((p || {}).price) || 0),
          }))
          .filter((p) => p.id && p.objects > 0 && p.days > 0 && p.price >= 0);
        if (parsed.length) return parsed;
      }
    } catch (e) {
      console.error('proPlans', e.message || e);
    }
    return PRO_PLANS_DEFAULT;
  }

  /**
   * Фойдаланувчининг амал қилаётган профессионал пакети ёки `null`.
   *
   * [user] — аллақачон ўқилган `users/{uid}` маълумоти. Функция
   * сўров юбормайди: аввал ҳар чақирувда ҳужжатни яна бир марта
   * ўқир эди, ҳолбуки чақирувчи уни аллақачон ўқиган бўлади.
   */
  function activeProPlan(user) {
    const pro = (user || {}).realtyPro;
    if (!pro || typeof pro !== 'object') return null;
    const until = pro.expiresAt && pro.expiresAt.toMillis
      ? pro.expiresAt.toMillis() : 0;
    if (!until || until < Date.now()) return null;
    // Пакет устига пакет олинганда ўринлар қўшилади, шунинг учун
    // жамғарма саноқ чегарасидан ошиб кетиши мумкин — ўқишда ҳам
    // чегараланади (эски ёзувлар учун ҳам).
    const objects = Math.min(
      MAX_PRO_OBJECTS,
      Math.round(Number(pro.objects) || 0),
    );
    if (objects <= 0) return null;
    return { objects, expiresAt: until, planId: String(pro.planId || '') };
  }

  exports.getRealtyProPlans = functions.https.onCall(async () => {
    return { plans: proPlans(await appDoc()) };
  });

  /**
   * Профессионал пакет сотиб олиш.
   *
   * Амал қилаётган пакет устига олинса, объект ўрни ва муддат
   * ҚЎШИЛАДИ — эски пакет куймайди (`purchaseRealtyTier` билан бир хил
   * мантиқ).
   */
  exports.purchaseRealtyProPackage = functions.https.onCall(
    async (data, context) => {
      const uid = requireUid(context);
      const d = data || {};

      const planId = String(d.planId || '').trim();
      const plan = proPlans(await appDoc()).find((p) => p.id === planId);
      if (!plan) throw fail('invalid-argument', 'bad_plan');
      // Калит фойдаланувчига ВА режага боғланади (қаранг: `purchaseRealtyPackage`).
      const fp = `plan:${plan.id}`;
      const idemRef = idemRefFor('realty_pro', uid, String(d.idempotencyKey || '').trim());
      const existingIdem = await idemRef.get();
      if (existingIdem.exists) return replayIdem(existingIdem.data(), uid, fp);

      const userRef = db.collection('users').doc(uid);
      const ledgerOpId = db.collection('realty_listings').doc().id;
      try {
        return await db.runTransaction(async (t) => {
          const idemSnap = await t.get(idemRef);
          if (idemSnap.exists) return replayIdem(idemSnap.data(), uid, fp);
          const userSnap = await t.get(userRef);
          if (!userSnap.exists) throw fail('not-found', 'user_not_found');
          const u = userSnap.data() || {};

          if (plan.price > 0) {
            const balance = u.bonusBalance || 0;
            if (balance < plan.price) {
              throw fail('failed-precondition', 'insufficient_balance', {
                price: plan.price, balance,
              });
            }
            const bonusCtx = await prepareWalletDebit(t, userRef.id, ledgerOpId);
            // Ягона ёзиш йўли (W-1).
            settlementLedger.walletPost(t, bonusCtx, {
              delta: -plan.price,
              kind: 'realty_pro_purchase',
              refType: 'realty_pro',
              refId: plan.id,
              meta: { planId: plan.id, objects: plan.objects, days: plan.days },
              postedBy: uid,
              postedRole: 'client',
              userWrite: 'update',
              walletLedgerType: 'realty_pro_purchase',
              walletAmount: plan.price,
              walletLedger: {
                debitCredit: 'debit',
                note: `Риэлтор пакети ${plan.id} — ${plan.objects} объект, `
                  + `${plan.days} кун`,
                refType: 'realty_pro',
                refId: plan.id,
              },
            });
          }

          const cur = u.realtyPro || {};
          const curUntil = cur.expiresAt && cur.expiresAt.toMillis
            ? cur.expiresAt.toMillis() : 0;
          const base = curUntil > Date.now() ? curUntil : Date.now();
          const expiresMs = base + plan.days * 24 * 60 * 60 * 1000;
          const objects = Math.min(
            MAX_PRO_OBJECTS,
            (curUntil > Date.now()
              ? Math.round(Number(cur.objects) || 0) : 0) + plan.objects,
          );

          t.set(userRef, {
            realtyPro: {
              planId: plan.id,
              objects,
              expiresAt: admin.firestore.Timestamp.fromMillis(expiresMs),
              updatedAt: admin.firestore.FieldValue.serverTimestamp(),
            },
          }, { merge: true });

          const res = {
            ok: true,
            planId: plan.id,
            objects,
            price: plan.price,
            expiresAt: expiresMs,
          };
          t.set(idemRef, {
            type: 'purchaseRealtyProPackage',
            uid,
            fp,
            result: res,
            createdAt: admin.firestore.FieldValue.serverTimestamp(),
          });
          return res;
        });
      } catch (e) {
        if (e instanceof functions.https.HttpsError) throw e;
        console.error('purchaseRealtyProPackage', e);
        throw fail('internal', 'purchase_failed');
      }
    });

  /** Пакет ҳисоблагичи — иловада доим кўриниб туриши учун. */
  exports.getRealtyQuota = functions.https.onCall(async (data, context) => {
    const uid = requireUid(context);
    // Битта ўқиш: калит ҳам, пакет ҳам шу ҳужжатда.
    const user = (await db.collection('users').doc(uid).get()).data() || {};
    const ownerKey = await ensureOwnerKey(uid, user);
    const pro = activeProPlan(user);
    const [used, app] = await Promise.all([countActiveListings(ownerKey), appDoc()]);
    return {
      used,
      limit: pro ? pro.objects : freeLimitFrom(app),
      isPro: pro !== null,
      proExpiresAt: pro ? pro.expiresAt : 0,
    };
  });

  /**
   * Жамоа аккаунти — ходимни компания пакетига улаш.
   *
   * Иш принципи: ходим компаниянинг `realtyOwnerKey` ини УЛАШАДИ.
   * Шунда ходим киритган объект ҳам компания объекти бўлиб қолади,
   * `assertOwner` эса иккаласига ҳам бирдек рухсат беради — алоҳида
   * «жамоа» жадвали ва унга қарайдиган қўшимча қоида керак эмас.
   *
   * Фақат профессионал пакет эгаси ходим қўша олади.
   */
  exports.addRealtyTeamMember = functions.https.onCall(
    async (data, context) => {
      const uid = requireUid(context);
      // Битта ўқиш: пакет ҳам, компания калити ҳам шу ҳужжатда.
      const user = (await db.collection('users').doc(uid).get()).data() || {};
      const pro = activeProPlan(user);
      if (!pro) throw fail('failed-precondition', 'pro_required');

      const memberPhone = canonicalUid(
        String((data || {}).phone || '').replace(/\D/g, ''),
      );
      if (!memberPhone || memberPhone.length < 9) {
        throw fail('invalid-argument', 'bad_phone');
      }
      if (memberPhone === uid) throw fail('invalid-argument', 'self');

      const memberRef = db.collection('users').doc(memberPhone);
      const memberSnap = await memberRef.get();
      if (!memberSnap.exists) throw fail('not-found', 'member_not_found');
      const member = memberSnap.data() || {};

      // Ходимнинг ўз эълонлари бўлса, уларни компанияга кўчириб
      // юбормаймиз — бу унинг шахсий контенти.
      const ownerKey = await ensureOwnerKey(uid, user);
      const memberKey = String(member.realtyOwnerKey || '');
      if (memberKey && memberKey !== ownerKey) {
        const own = await db.collection('realty_listings')
          .where('ownerKey', '==', memberKey).limit(1).get();
        if (!own.empty) throw fail('failed-precondition', 'member_has_listings');
      }

      await memberRef.set({
        realtyOwnerKey: ownerKey,
        realtyTeamOwner: uid,
      }, { merge: true });

      return { ok: true, memberPhone };
    });

  /** Ходимни жамоадан чиқариш — ўз калитини қайта олади. */
  exports.removeRealtyTeamMember = functions.https.onCall(
    async (data, context) => {
      const uid = requireUid(context);
      const memberPhone = canonicalUid(
        String((data || {}).phone || '').replace(/\D/g, ''),
      );
      if (!memberPhone) throw fail('invalid-argument', 'bad_phone');

      const memberRef = db.collection('users').doc(memberPhone);
      const snap = await memberRef.get();
      if (String((snap.data() || {}).realtyTeamOwner || '') !== uid) {
        throw fail('permission-denied', 'not_team_owner');
      }
      await memberRef.set({
        realtyOwnerKey: crypto.randomBytes(12).toString('hex'),
        realtyTeamOwner: admin.firestore.FieldValue.delete(),
      }, { merge: true });
      return { ok: true };
    });

  // ─── 5-босқич: видеони эълонга боғлаш ─────────────────────────
  // Концепциянинг 3-бўлими: видеони матнли эълонга боғлаш ИХТИЁРИЙ.
  // Боғланса, эълон охирида «Видеони кўриш» тугмаси пайдо бўлади ва
  // айнан шу объект видеосини очади. Боғланмаса — эълон тугмасиз,
  // одатдагидек кўринади.

  /**
   * Видеони объектга боғлаш.
   *
   * Клип КИМНИКИ эканини ва тури (бепул AVAGram ёки пуллик реклама)
   * серверда аниқланади — клиент «бу реклама видеоси» деб айта
   * олмайди. Бепул/пуллик фарқи `tv_clips.category === 'ad'` бўйича.
   */
  exports.linkRealtyVideo = functions.https.onCall(async (data, context) => {
    const uid = requireUid(context);
    const d = data || {};
    const listingId = String(d.listingId || '').trim();
    const clipId = String(d.clipId || '').trim();
    if (!listingId || !clipId) throw fail('invalid-argument', 'bad_args');

    await assertOwner(listingId, uid);

    const clipSnap = await db.collection('tv_clips').doc(clipId).get();
    if (!clipSnap.exists) throw fail('not-found', 'clip_not_found');
    const clip = clipSnap.data() || {};
    if (canonicalUid(String(clip.ownerPhone || '')) !== uid) {
      throw fail('permission-denied', 'not_clip_owner');
    }
    if (clip.status !== 'active') {
      throw fail('failed-precondition', 'clip_not_active');
    }

    const isAd = String(clip.category || '') === 'ad';
    await db.collection('realty_listings').doc(listingId).update({
      [isAd ? 'adClipId' : 'avagramClipId']: clipId,
      updatedAt: ts(),
    });
    return { ok: true, clipId, paid: isAd };
  });

  /** Видео боғламасини олиб ташлаш — клипнинг ўзи ўчирилмайди. */
  exports.unlinkRealtyVideo = functions.https.onCall(async (data, context) => {
    const uid = requireUid(context);
    const listingId = String((data || {}).listingId || '').trim();
    if (!listingId) throw fail('invalid-argument', 'listing_required');
    await assertOwner(listingId, uid);
    await db.collection('realty_listings').doc(listingId).update({
      avagramClipId: '',
      adClipId: '',
      updatedAt: ts(),
    });
    return { ok: true };
  });

  // ─── Админ панел ───────────────────────────────────────────────
  // `admin_jobs_service.dart` билан бир хил нақш: текширув сервер
  // томонда `assertAdmin()` да, Firestore rules'га таянилмайди.

  /** Admin: эълонни блоклаш / тиклаш / текширувдан ўтказиш. */
  exports.adminSetRealtyStatus = functions.https.onCall(
    async (data, context) => {
      const d = data || {};
      const adminPhone = await assertAdmin(d.adminPhone, context);
      const listingId = String(d.listingId || '').trim();
      const status = String(d.status || '').trim();
      if (!listingId) throw fail('invalid-argument', 'listing_required');
      if (!['active', 'pending', 'blocked'].includes(status)) {
        throw fail('invalid-argument', 'bad_status');
      }
      await db.collection('realty_listings').doc(listingId).update({
        status,
        adminNote: String(d.adminNote || '').trim().slice(0, 300),
        moderatedAt: ts(),
        moderatedBy: String(adminPhone || '').slice(0, 20),
        updatedAt: ts(),
      });
      return { ok: true, status };
    });

  /**
   * Admin: объект сонлари — бепул лимит, ахборот пакети ўлчамлари/нархлари,
   * профессионал режалар (2026-10-18). Аввал бу сонлар кодда қотирилган эди.
   *
   * Нега callable (клиент тўғридан-тўғри `settings/app`га ёзмайди): қиймат
   * СЕРВЕРДА текширилади (чегара, такрор, «катта пакет қиммат эмас») ва ҳар
   * ўзгариш `admin_audit`га (ким, қачон, нима эди → нима бўлди) ёзилади —
   * тариф ўзгартириш ҳассос амал (41-қоида). Кучга киради: келаси чақирувдан
   * (кеш йўқ — қаранг: `appDoc`). Мавжуд эълон ва аввал сотиб олинган
   * пакетлар ўзгармайди.
   */
  exports.adminSetRealtyCounts = functions.https.onCall(
    async (data, context) => {
      const d = data || {};
      const adminPhone = await assertAdmin(d.adminPhone, context);
      // `assertAdmin` диспетчерни ҳам ўтказади; тариф/лимит — фақат админ
      // ва супер-админ (Firestore қоидасидаги `isAdmin()` билан бир хил даража).
      const roleSnap = await db.collection('users').doc(String(adminPhone)).get();
      const role = String((roleSnap.data() || {}).role || '');
      if (role !== 'admin' && role !== 'superadmin') {
        throw fail('permission-denied', 'admin_only');
      }

      let parsed;
      try {
        parsed = parseCounts(d, { maxProObjects: MAX_PRO_OBJECTS });
      } catch (e) {
        if (e instanceof CountsError) {
          throw fail('invalid-argument', e.reason, e.details);
        }
        throw e;
      }

      const ref = db.collection('settings').doc('app');
      const del = admin.firestore.FieldValue.delete();
      await db.runTransaction(async (t) => {
        const snap = await t.get(ref);
        const before = snap.exists ? (snap.data() || {}) : {};
        t.set(ref, {
          realtyFreeLimit: parsed.freeLimit === null ? del : parsed.freeLimit,
          realtyPackagePricing: parsed.packagePricing,
          realtyProPlans: parsed.proPlans,
          realtyCountsUpdatedAt: ts(),
        }, {
          mergeFields: [
            'realtyFreeLimit', 'realtyPackagePricing', 'realtyProPlans',
            'realtyCountsUpdatedAt',
          ],
        });
        t.set(db.collection('admin_audit').doc(), {
          kind: 'realty_counts_changed',
          actor: String(adminPhone || '').slice(0, 20),
          before: {
            freeLimit: before.realtyFreeLimit === undefined ? null : before.realtyFreeLimit,
            packagePricing: before.realtyPackagePricing || null,
            proPlans: before.realtyProPlans || null,
          },
          after: {
            freeLimit: parsed.freeLimit,
            packagePricing: parsed.packagePricing,
            proPlans: parsed.proPlans,
          },
          at: ts(),
        });
      });

      return {
        ok: true,
        freeLimit: parsed.freeLimit,
        packagePricing: parsed.packagePricing,
        proPlans: parsed.proPlans,
      };
    });

  /** Admin: эълонни бутунлай ўчириш. */
  exports.adminDeleteRealtyListing = functions.https.onCall(
    async (data, context) => {
      const d = data || {};
      await assertAdmin(d.adminPhone, context);
      const listingId = String(d.listingId || '').trim();
      if (!listingId) throw fail('invalid-argument', 'listing_required');
      await deleteListingDeep(db.collection('realty_listings').doc(listingId));
      return { ok: true };
    });

  /**
   * Муддати тугаган объектларни ўчириш (концепция, 9-бўлим: СРОЧНО ёки
   * РЕКЛАМА муддати тугаса объектнинг ЎЗИ ўчирилади — лентадан ҳам,
   * харитадан ҳам). Бепул ОДДИЙ ҳам шу қоида бўйича яшайди.
   *
   * Кунига бир марта; клиент лентада ҳам `expiresAt` ни текширади,
   * шунинг учун бу оралиқ фойдаланувчига кўринмайди.
   *
   * Иккинчи ўтиш — ҳимоя тўри ва ЭСКИ ЁЗУВЛАР учун: 2026-10-02 гача
   * пуллик даража тугаганда объект ўчмай, ОДДИЙга қайтар эди, шунинг
   * учун базада `tierUntil` ўтган, лекин `expiresAt` узоқ ёзувлар
   * қолган бўлиши мумкин.
   *
   * ⚠️ `tier` бўйича филтр МАЖБУРИЙ. Усиз (`tierUntil <= now` ёлғиз)
   * сўров ОДДИЙ эълонларни ҳам тортар эди: уларда `tierUntil` —
   * `null`, Firestore эса `null` ни ҳар қандай `Timestamp` дан кичик
   * деб ҳисоблайди ва тартибда биринчи қўяди. Натижада саҳифа
   * тўлалигича ОДДИЙ ёзувлар билан тўлиб, пуллик даражаси тугаганлар
   * навбатга ҲЕЧ ҚАЧОН етмай қоларди.
   */
  exports.realtyExpirySweep = functions
    .runWith(fnCaps.scheduler({ timeoutSeconds: 540 }))
    .pubsub.schedule('20 0 * * *')
    .timeZone('Asia/Tashkent')
    .onRun(async () => {
      const now = admin.firestore.Timestamp.now();

      // 1) Муддати тугаган объектлар — ёпиқ ҳужжати билан ўчирилади.
      let deleted = 0;
      for (let round = 0; round < 10; round += 1) {
        const snap = await db.collection('realty_listings')
          .where('expiresAt', '<=', now)
          .limit(150)
          .get();
        if (snap.empty) break;
        for (const doc of snap.docs) {
          try {
            await deleteListingDeep(doc.ref);
            deleted += 1;
          } catch (e) {
            console.error('realtyExpirySweep delete', doc.id, e.message || e);
          }
        }
        if (snap.size < 150) break;
      }

      // 2) Пуллик даража муддати тугаганлар — булар ҳам ўчирилади
      //    (ОДДИЙга қайтиш олиб ташланди, эга қарори 2026-10-02).
      let tierExpired = 0;
      for (let round = 0; round < 10; round += 1) {
        const snap = await db.collection('realty_listings')
          .where('tier', 'in', ['promo', 'urgent'])
          .where('tierUntil', '<=', now)
          .limit(150)
          .get();
        if (snap.empty) break;
        for (const doc of snap.docs) {
          try {
            await deleteListingDeep(doc.ref);
            tierExpired += 1;
          } catch (e) {
            console.error('realtyExpirySweep tier', doc.id, e.message || e);
          }
        }
        if (snap.size < 150) break;
      }

      console.log(
        `realtyExpirySweep deleted=${deleted} tierExpired=${tierExpired}`,
      );
      return null;
    });

  /**
   * Муддат тугашидан 1 кун олдин эгасига огоҳлантириш + «узайтириш»
   * таклифи (концепциянинг 9-бўлимидаги тавсия).
   *
   * Иккита фойдаси бор: объект тасодифан ўчиб кетмайди ва AVA такрорий
   * тўлов олади. `expiryWarnedAt` — бир хил эълон учун такрор хабар
   * юборилмаслиги учун.
   */
  exports.realtyExpiryWarning = functions
    .runWith(fnCaps.scheduler({ timeoutSeconds: 540 }))
    .pubsub.schedule('0 10 * * *')
    .timeZone('Asia/Tashkent')
    .onRun(async () => {
      const now = Date.now();
      const horizon = admin.firestore.Timestamp.fromMillis(
        now + 24 * 60 * 60 * 1000,
      );
      const snap = await db.collection('realty_listings')
        .where('expiresAt', '<=', horizon)
        .limit(300)
        .get();

      let sent = 0;
      for (const doc of snap.docs) {
        const d = doc.data() || {};
        if (d.expiryWarnedAt) continue;
        const exp = d.expiresAt && d.expiresAt.toMillis
          ? d.expiresAt.toMillis() : 0;
        if (!exp || exp <= now) continue; // аллақачон тугаган — sweep иши
        try {
          // Эганинг рақами ёпиқ ҳужжатда (очиқда фақат `ownerKey`).
          const priv = await doc.ref.collection('private').doc('detail').get();
          const ownerId = String((priv.data() || {}).ownerId || '');
          if (!ownerId) continue;
          await notifyUserInApp({
            userId: ownerId,
            title: '🏠 Эълон муддати тугаяпти',
            body: `«${String(d.title || '').slice(0, 60)}» эртага лентадан `
              + 'ўчади. Муддатни узайтиришингиз мумкин.',
            category: 'info',
            source: 'realty',
            dataType: 'realty_expiry',
            screen: 'realty_my',
            extraData: { listingId: doc.id },
          });
          await doc.ref.update({
            expiryWarnedAt: admin.firestore.FieldValue.serverTimestamp(),
          });
          sent += 1;
        } catch (e) {
          console.error('realtyExpiryWarning', doc.id, e.message || e);
        }
      }
      console.log('realtyExpiryWarning sent', sent);
      return null;
    });
}

module.exports = { attachRealty };
