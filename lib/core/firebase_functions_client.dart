import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import 'auth_ready.dart';

/// Auth / device-binding callables — Europe (Firestore `eur3` ga yaqin).
class AvaFunctions {
  AvaFunctions._();

  static const authRegion = 'europe-west1';

  static FirebaseFunctions get auth =>
      FirebaseFunctions.instanceFor(region: authRegion);

  // ── Бош экран / ишга тушиш callable'лари — Европа нусхаси (эга 2026-12-15, 3-тўлқин B) ──
  // Firestore eur3 да, бу функциялар аввал фақат us-central1 да эди (+≈130 мс чақирувга, +≈100 мс ҳар Firestore
  // мурожаатига). Сервер ўтиш даврида ИККАЛА нусхани беради: Америка `<ном>` (эски APK'лар) ва Европа `<ном>Eu`
  // (functions/home_callables_eu.js — рўйхат шу билан бир хил бўлиши шарт). Чақирув ФАҚАТ [callHome] орқали.

  static const homeRegion = 'europe-west1';
  static const homeEuSuffix = 'Eu';

  /// Далил: 2026-12-08…15 production логи + бош экран/ишга тушиш чақирув жойлари.
  /// Эга 2026-12-22 («маҳсулот қўшиш секин очилади» аудити): ҳамкор ҳолати ва ҳамкор маҳсулотлари рўйхати ҳам шу йўлда —
  /// бозор «+» тез йўли ва кабинет шуларни кутади; Америкадан eur3 га 2–5 кетма-кет Firestore мурожаати эди.
  static const homeCallables = <String>{
    'getSupermarketAccess',
    'getHolidayCatalog',
    'insuranceGetMyState',
    'getMyIncentiveOffers',
    'getCustomerPendingConfirmations',
    'recordSplashImpressions',
    'partnerGetSmRegistration',
    'partnerListSupermarketOffers',
  };

  static bool isHome(String name) => homeCallables.contains(name);

  /// Телефон токени ШАРТ бўлган бош экран callable'лари (эга 2026-12-15, «ҳа, қил»). Сервер аноним (телефонсиз)
  /// сессияни `unauthenticated` (401) билан рад этади — коддан: getSupermarketAccess (supermarket.js
  /// `callerUidOrThrow`), getHolidayCatalog (holiday.js `callerUid`), insuranceGetMyState (car_insurance.js
  /// `callerKey`), getMyIncentiveOffers (incentives.js `requireUser`), getCustomerPendingConfirmations
  /// (customer_confirm.js `requirePhoneUid`). `recordSplashImpressions` аноним калит (`a_<uid>`) билан ишлайди —
  /// бу рўйхатда ЙЎҚ (чақирилаверади). Янги бош экран callable'и сукут бўйича чақирилади (аввалги хатти-ҳаракат).
  /// Эга 2026-12-22: ҳамкор callable'лари ҳам телефон шарт (supermarket.js `callerUidOrThrow` / `requirePartner`).
  static const phoneOnlyHomeCallables = <String>{
    'getSupermarketAccess',
    'getHolidayCatalog',
    'insuranceGetMyState',
    'getMyIncentiveOffers',
    'getCustomerPendingConfirmations',
    'partnerGetSmRegistration',
    'partnerListSupermarketOffers',
  };

  /// Ўтказиб юборилган чақирувнинг хатоси — сервер 401 и билан бир хил код (`unauthenticated`, details.code
  /// `UNAUTHENTICATED`): чақирувчи аввалги «чақирув муваффақиятсиз» йўлидан ўтади, янги хато кўрсатилмайди.
  static const anonSkippedMessage = 'ANON_SESSION_PHONE_REQUIRED';

  /// Аноним (телефонсиз) Firebase сессияси — тестда алмаштирилади.
  @visibleForTesting
  static bool Function() debugIsAnonymousSession = _isAnonymousSession;

  /// Firebase Auth ишламаса (тест, ишга тушмаган) — `false`: аввалгидек чақирилади.
  static bool _isAnonymousSession() {
    try {
      final u = FirebaseAuth.instance.currentUser;
      return u != null && u.isAnonymous && (u.phoneNumber ?? '').isEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Европадаги ном: `getHolidayCatalog` → `getHolidayCatalogEu`; рўйхатда йўқ — ўзи.
  static String homeName(String name) => isHome(name) ? '$name$homeEuSuffix' : name;

  /// Минтақа бўйича нусха — тестда алмаштирилади (Firebase'сиз).
  @visibleForTesting
  static FirebaseFunctions Function(String region) debugInstanceFor =
      _instanceFor;

  static FirebaseFunctions _instanceFor(String region) =>
      FirebaseFunctions.instanceFor(region: region);

  /// Америка нусхаси (фақат Европа нусхаси топилмаганда) — тестда алмаштирилади.
  @visibleForTesting
  static FirebaseFunctions Function() debugDefaultInstance = _defaultInstance;

  static FirebaseFunctions _defaultInstance() => FirebaseFunctions.instance;

  static FirebaseFunctions get home => debugInstanceFor(homeRegion);

  /// Бош экран callable'и: Auth тайёрлигини кутади ([AuthReady.wait], кўпи билан 3 с) → Европа нусхаси `<ном>Eu`.
  /// Европа нусхаси йўқ (`not-found`: ҳали деплой қилинмаган ёки қайтарилган) — Америка нусхаси `<ном>` (функция
  /// ишламаган, такрор хавфсиз). Бошқа хатолар — ўзгармай чақирувчига (у аввалгидек ишлайди).
  /// Аноним сессия + [phoneOnlyHomeCallables] — тармоққа чиқилмайди (сервер барибир 401 берарди), ўша
  /// `unauthenticated` хатоси ташланади (эга 2026-12-15).
  /// [functions] — тестдаги сохта нусха (Европа ўрнига ҳам, Америка ўрнига ҳам).
  static Future<HttpsCallableResult<T>> callHome<T>(
    String name, [
    Object? data,
    FirebaseFunctions? functions,
  ]) async {
    assert(isHome(name), 'callHome: $name бош экран рўйхатида йўқ');
    await AuthReady.wait();
    if (phoneOnlyHomeCallables.contains(name) && debugIsAnonymousSession()) {
      debugPrint('[AvaFunctions] HOME_CALLABLE_SKIPPED_ANON $name');
      throw FirebaseFunctionsException(
        code: 'unauthenticated',
        message: anonSkippedMessage,
        details: const <String, dynamic>{'code': 'UNAUTHENTICATED'},
      );
    }
    try {
      return await (functions ?? home).httpsCallable(homeName(name)).call<T>(data);
    } on FirebaseFunctionsException catch (e) {
      if (e.code != 'not-found') rethrow;
      debugPrint('[AvaFunctions] HOME_CALLABLE_EU_NOT_FOUND $name → us-central1');
      return (functions ?? debugDefaultInstance()).httpsCallable(name).call<T>(data);
    }
  }

  // ── «Таклиф бонуси» callable'лари (эга 2026-12-26) — us-central1, Европа нусхаси ЙЎҚ ──
  // Сервер: functions/invite_bonus.js — `functions.https.onCall` (минтақа берилмаган → us-central1) ва
  // functions/home_callables_eu.js рўйхатида йўқ. Шунинг учун [homeCallables] га ҚЎШИЛМАЙДИ: акс ҳолда ҳар чақирув
  // аввал мавжуд бўлмаган `<ном>Eu` га бориб `not-found` оларди (ортиқча тармоқ айланиши) ва икки рўйхат тести бузиларди.

  /// Америка (us-central1) нусхасидаги, телефон токени ШАРТ callable'лар (сервер `PHONE_REQUIRED` → `unauthenticated`).
  /// Чақирув ФАҚАТ [callUsPhoneOnly] орқали.
  static const usPhoneOnlyCallables = <String>{
    'getMyInviteLink',
    'claimInvite',
  };

  /// Аноним сессияда ўтказиб юборилган [usPhoneOnlyCallables] чақируви — сервер жавоби билан бир хил ички код.
  static const phoneRequiredCode = 'PHONE_REQUIRED';

  /// [usPhoneOnlyCallables]: Auth тайёрлигини кутади ([AuthReady.wait]) → us-central1 `<ном>`. Аноним (телефонсиз)
  /// сессия — тармоққа чиқилмайди, сервер берадиган ўша `unauthenticated` (details.code [phoneRequiredCode],
  /// message [anonSkippedMessage]) ташланади. [functions] — тестдаги сохта нусха.
  static Future<HttpsCallableResult<T>> callUsPhoneOnly<T>(
    String name, [
    Object? data,
    FirebaseFunctions? functions,
  ]) async {
    assert(usPhoneOnlyCallables.contains(name), 'callUsPhoneOnly: $name рўйхатда йўқ');
    await AuthReady.wait();
    if (debugIsAnonymousSession()) {
      debugPrint('[AvaFunctions] US_CALLABLE_SKIPPED_ANON $name');
      throw FirebaseFunctionsException(
        code: 'unauthenticated',
        message: anonSkippedMessage,
        details: const <String, dynamic>{'code': phoneRequiredCode},
      );
    }
    return (functions ?? debugDefaultInstance()).httpsCallable(name).call<T>(data);
  }

  @visibleForTesting
  static void resetForTest() {
    debugInstanceFor = _instanceFor;
    debugDefaultInstance = _defaultInstance;
    debugIsAnonymousSession = _isAnonymousSession;
  }
}
