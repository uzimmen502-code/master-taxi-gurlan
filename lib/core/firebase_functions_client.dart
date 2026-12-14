import 'package:cloud_functions/cloud_functions.dart';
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
  static const homeCallables = <String>{
    'getSupermarketAccess',
    'getHolidayCatalog',
    'insuranceGetMyState',
    'getMyIncentiveOffers',
    'getCustomerPendingConfirmations',
    'recordSplashImpressions',
  };

  static bool isHome(String name) => homeCallables.contains(name);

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
  /// [functions] — тестдаги сохта нусха (Европа ўрнига ҳам, Америка ўрнига ҳам).
  static Future<HttpsCallableResult<T>> callHome<T>(
    String name, [
    Object? data,
    FirebaseFunctions? functions,
  ]) async {
    assert(isHome(name), 'callHome: $name бош экран рўйхатида йўқ');
    await AuthReady.wait();
    try {
      return await (functions ?? home).httpsCallable(homeName(name)).call<T>(data);
    } on FirebaseFunctionsException catch (e) {
      if (e.code != 'not-found') rethrow;
      debugPrint('[AvaFunctions] HOME_CALLABLE_EU_NOT_FOUND $name → us-central1');
      return (functions ?? debugDefaultInstance()).httpsCallable(name).call<T>(data);
    }
  }

  @visibleForTesting
  static void resetForTest() {
    debugInstanceFor = _instanceFor;
    debugDefaultInstance = _defaultInstance;
  }
}
