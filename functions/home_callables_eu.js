'use strict';

/**
 * Бош экран / ишга тушиш callable'ларининг ЕВРОПА нусхаси — эга 2026-12-15 (3-тўлқин B).
 *
 * Сабаб (ўлчов, 12-14 тезлик аудити): Firestore `eur3`, бу функциялар `us-central1` — ҳар чақирувга ≈+130 мс,
 * ҳар Firestore мурожаатига ≈+100 мс. Европа нусхаси (`europe-west1`) Firestore'га яқин.
 *
 * Ўтиш даври (эски APK'лар us-central1'ни чақиради):
 *  - АМЕРИКА нусхаси (`<ном>`) ЎЗГАРМАЙДИ — эски иловалар ишлайверади;
 *  - ЕВРОПА нусхаси — алоҳида НОМ `<ном>Eu` (`europe-west1`). Бир экспорт иккала минтақада бўлса, minInstances
 *    иккаласига тушарди (getSupermarketAccess доим уйғоқ — бўш нарх 2×; эга 2026-12-15: «minInstances
 *    ТАКРОРЛАНМАСИН»). Алоҳида ном бўлгани учун Европа деплойи фақат ҚЎШАДИ — Америка функцияларига тегмайди.
 *  - Ишлов берувчи (handler) БИТТА: Европа нусхаси Америка экспортининг `run`ини чақиради (firebase-functions v1
 *    `Runnable.run`) — мантиқ, авторизация ва хатолар айнан бир хил (ягона манба, §7). context (auth, App Check)
 *    Европа функциясининг ўз текширувидан ўтган ҳолда узатилади.
 *  - Европа нусхасида minInstances ЙЎҚ (атайлаб). Кесиб ўтиш (US трафик тугагач minInstances'ни Европага кўчириш,
 *    кейин US нусхасини ўчириш) — эганинг алоҳида рухсати билан.
 *
 * Илова томони: `lib/core/firebase_functions_client.dart` (`AvaFunctions.homeCallables`) — рўйхат шу билан бир хил
 * бўлиши шарт (functions/test/home_callables_eu.test.js иккала рўйхатни солиштиради, агар ўша файл бўлса).
 */

const fnCaps = require('./function_caps');

const EU_REGION = 'europe-west1';
const EU_SUFFIX = 'Eu';

/**
 * Ном → Европа нусхаси созламаси. Далил: 2026-12-08…15 production логи (7 кун) ва иловадаги бош экран чақирувлари.
 *   hot: true — fnCaps.hotCallable (512 MB); false — сукут (256 MB).
 *   warm: true — minInstances 1 (эга 2026-12-20/22); Америка нусхаси шу пайтдан уйғоқ ЭМАС (иккаласи бирга эмас).
 */
const HOME_CALLABLES_EU = Object.freeze({
  // home_markets_block.dart, home_holiday_cards → holidayAvailable, AI пуфакча. 7 кун: 86 чақирув, p50 976 мс.
  // Эга 2026-12-20 («ок», splash V2): доим уйғоқлик (minInstances 1) Америка нусхасидан ШУ Европа нусхасига кўчди
  // (янги APK'лар Европани чақиради; US 5 кунда 9 чақирув). Уйғоқ функция — 256 MB (бўш нарх 2× бўлмасин, эга қарори).
  getSupermarketAccess: Object.freeze({ hot: false, warm: true }),
  // home_holiday_cards (саватча / бозор байрами). 77 чақирув, p50 1337 мс.
  getHolidayCatalog: Object.freeze({ hot: true }),
  // «Суғурта» карточкаси дарвозаси (home_lite_cards → carInsuranceHomeVisible). 68 чақирув, p50 2073 мс.
  insuranceGetMyState: Object.freeze({ hot: true }),
  // home_screen → IncentiveOffersFlow.run (сессияда бир марта). 46 чақирув, p50 1725 мс.
  getMyIncentiveOffers: Object.freeze({ hot: true }),
  // home_screen → CustomerConfirmBanner (хусусият ёқилган бўлса). 24 чақирув, p50 1737 мс.
  getCustomerPendingConfirmations: Object.freeze({ hot: true }),
  // splash тугагач SplashAdPrefetcher (кунига ≤ 1, фонда — фойдаланувчи кутмайди). 20 чақирув.
  recordSplashImpressions: Object.freeze({ hot: false }),
  // Эга 2026-12-22: ҳамкор кабинети (production лог: partnerGetSmRegistration 0.3–1.6 с, бўшдан кейин 4.7–5.9 с; ҳар
  // Firestore мурожаати us-central1 → eur3 ≈+100 мс). Доим уйғоқлик (minInstances 1) Америка нусхасидан ШУ Европа
  // нусхаларига кўчди (getSupermarketAccess 12-20 каби). Хотира 256 MB (сукут): Америка нусхалари ҳам 256 MB да ишлаган;
  // энг оғири — partnerListSupermarketOffers (≤ 1000 таклиф, кичик майдонлар), бўш нарх 2× бўлмасин (эга қарори).
  partnerGetSmRegistration: Object.freeze({ hot: false, warm: true }),
  partnerListSupermarketOffers: Object.freeze({ hot: false, warm: true }),
});

const euNameOf = (name) => `${name}${EU_SUFFIX}`;

/**
 * index.js'нинг ЭНГ ОХИРИДА чақирилади (ҳамма attach'лардан кейин — Америка экспортлари тайёр бўлиши керак).
 * Манба топилмаса ёки ном банд бўлса — модул юкланишида хато: деплойдаги функция қидируви (discovery) ҳам шу кодни
 * ишлатади, шунинг учун нотўғри рўйхат production'га чиқмайди.
 */
function attachHomeCallablesEu(exportsObj, { functions }) {
  for (const [name, cfg] of Object.entries(HOME_CALLABLES_EU)) {
    const us = exportsObj[name];
    if (!us || typeof us.run !== 'function' || !us.__endpoint || !us.__endpoint.callableTrigger) {
      throw new Error(`HOME_CALLABLE_EU_SOURCE_MISSING ${name}`);
    }
    const euName = euNameOf(name);
    if (Object.prototype.hasOwnProperty.call(exportsObj, euName)) {
      throw new Error(`HOME_CALLABLE_EU_NAME_TAKEN ${euName}`);
    }
    // Тайм-аут Америка нусхасиникидек (берилган бўлса); minInstances фақат `warm: true` да (эга 2026-12-20).
    const t = us.__endpoint.timeoutSeconds;
    const base = typeof t === 'number' ? { timeoutSeconds: t } : {};
    let opts = cfg.hot ? fnCaps.hotCallable(base) : base;
    if (cfg.warm) opts = { ...opts, minInstances: 1 };
    // Ҳар функцияга ЯНГИ builder (4e17bb06 / f4b92f1f сабоғи: умумий builder созламаси бошқасига юқади).
    exportsObj[euName] = functions.region(EU_REGION).runWith(opts)
      .https.onCall((data, context) => us.run(data, context));
  }
}

module.exports = { HOME_CALLABLES_EU, EU_REGION, EU_SUFFIX, euNameOf, attachHomeCallablesEu };
