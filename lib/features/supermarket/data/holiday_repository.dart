import 'dart:async';
import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/firebase_functions_client.dart';
import '../domain/sm_access.dart';
import '../domain/sm_holiday.dart';
import 'supermarket_repository.dart';

/// «Байрам саватчаси» маълумот манбаи (сервер 5eb77906, `functions/holiday.js`). Тестда сохта.
abstract class HolidayApi {
  /// `getHolidayCatalog()` — фойдаланувчига кўринадиган байрамлар ва саватлар (internal тестерлар ҳам).
  Future<HolidayCatalog> loadCatalog();

  /// `buildHolidayBasket` → қаторлар + тизим ўзгаришлари. Хато — [SmCallError].
  Future<HolidayBuildResult> build({required String basketId, int? guests, int? budget});

  /// `claimRelativesBonus()` → хом жавоб (идемпотент; шартлар бажарилган бўлса бонус беради).
  Future<Object?> claimRelativesBonus();
}

class FirebaseHolidayApi implements HolidayApi {
  FirebaseHolidayApi({FirebaseFunctions? functions})
      : _injectedFns = functions,
        _fns = functions ?? FirebaseFunctions.instance;

  final FirebaseFunctions _fns;

  /// Тестда берилган нусха (`null` — бош экран callable'и [AvaFunctions.callHome] Европа нусхаси).
  final FirebaseFunctions? _injectedFns;

  Future<Object?> _call(String name, Map<String, dynamic> data) async {
    try {
      // Бош экран callable'и (getHolidayCatalog) — Европа нусхаси + Auth тайёрлиги (эга 2026-12-15).
      final res = AvaFunctions.isHome(name)
          ? await AvaFunctions.callHome<Object?>(name, data, _injectedFns)
          : await _fns.httpsCallable(name).call<Object?>(data);
      return res.data;
    } on FirebaseFunctionsException catch (e) {
      final details = e.details is Map ? e.details as Map : const {};
      final code = (details['code'] ?? e.code).toString();
      debugPrint('[Holiday] $name failed grpc=${e.code} code=$code');
      throw SmCallError(smErrorKey(grpcCode: e.code, details: e.details), code, messages: smNames(details['messages']));
    }
  }

  @override
  Future<HolidayCatalog> loadCatalog() async {
    final raw = await _call('getHolidayCatalog', const {});
    unawaited(HolidayCatalogCache.persistRaw(raw));
    return HolidayCatalog.fromMap(raw);
  }

  @override
  Future<HolidayBuildResult> build({required String basketId, int? guests, int? budget}) async =>
      HolidayBuildResult.fromMap(await _call('buildHolidayBasket', {
        'basketId': basketId,
        if (guests != null) 'guests': guests,
        if (budget != null) 'budget': budget,
      }));

  @override
  Future<Object?> claimRelativesBonus() => _call('claimRelativesBonus', const {});
}

/// Бош саҳифа / қариндошлар / байрам экрани учун каталог кеши (37-банд): 10 дақиқа. Хато — бўш (хавфсиз томон).
/// Охирги каталог телефонда (эга 2026-11-30: бош экран карточкалари кечикмасин) — илова очилганда [restore] билан
/// [HolidayCatalogCache.cached] дарҳол тўлади (вақти йўқ — биринчи [HolidayCatalogCache.get] барибир серверни сўрайди).
const _kHolidayCatalogPref = 'holiday_catalog_cache_v1';

/// Бош экран учун: сақланган каталогдан бугунги бозор мақсадли байрам (серверсиз; йўқ — `null`).
HolidayOccasion? holidayMarketCached({DateTime? today}) {
  final c = HolidayCatalogCache.cached;
  return c == null ? null : holidayMarketOccasion(c.occasions, today ?? smTashkentDate());
}

class HolidayCatalogCache {
  HolidayCatalogCache._();

  static const ttl = Duration(minutes: 10);
  static HolidayCatalog? _value;
  static DateTime? _at;
  static Future<HolidayCatalog>? _inflight;

  static HolidayCatalog? get cached => _value;

  static Future<void> persistRaw(Object? raw) async {
    try {
      await (await SharedPreferences.getInstance()).setString(_kHolidayCatalogPref, jsonEncode(raw));
    } catch (_) {}
  }

  /// Илова ишга тушганда (runApp'дан олдин).
  static Future<void> restore() async {
    try {
      final s = (await SharedPreferences.getInstance()).getString(_kHolidayCatalogPref);
      if (s != null && s.isNotEmpty && _value == null) _value = HolidayCatalog.fromMap(jsonDecode(s));
    } catch (_) {}
  }

  static Future<HolidayCatalog> get(HolidayApi api, {bool force = false}) {
    final at = _at;
    if (!force && _value != null && at != null && DateTime.now().difference(at) < ttl) return Future.value(_value);
    return _inflight ??= () async {
      try {
        final v = await api.loadCatalog();
        _value = v;
        _at = DateTime.now();
        return v;
      } catch (e) {
        debugPrint('[Holiday] HOLIDAY_CATALOG_FAILED: $e');
        return HolidayCatalog.empty;
      } finally {
        _inflight = null;
      }
    }();
  }

  @visibleForTesting
  static void resetForTest([HolidayCatalog? value]) {
    _value = value;
    _at = value == null ? null : DateTime.now();
    _inflight = null;
  }
}

/// Ҳафталик саватча карточкаси/тугмаси (эга 2026-11-28): ФАҚАТ супермаркет рухсати (модул + сервер) — байрам
/// ёқилганлиги шарт ЭМАС. Каталог кешга олдиндан юкланади (туғилган кун сарлавҳаси, «Яқинлар» экрани учун).
Future<bool> holidayAvailable({required bool smOpenable, SupermarketApi? smApi, HolidayApi? api}) async {
  if (!smOpenable) return false;
  // Рухсат ва каталог — ПАРАЛЛЕЛ (аввал кетма-кет эди; эга 2026-11-30: «кечикиб чиқишини тузат»).
  final catalog = HolidayCatalogCache.get(api ?? FirebaseHolidayApi());
  final SmAccess access = await SupermarketAccessCache.get(smApi ?? FirebaseSupermarketApi());
  if (!access.allowed) return false;
  await catalog;
  return holidayCardVisible(smOpenable: smOpenable, smAllowed: access.allowed);
}

/// Бозор мақсадли фаол байрам (Қурбон ҳайит → Мол бозори) — супермаркет рухсатисиз (эга 2026-11-28; сервер
/// каталоги уни супермаркет ёпиқ бўлса ҳам қайтаради). Йўқ — `null`. Каталог кешдан (10 дақиқа).
Future<HolidayOccasion?> holidayMarketAvailable({HolidayApi? api, DateTime? today}) async {
  final cat = await HolidayCatalogCache.get(api ?? FirebaseHolidayApi());
  return holidayMarketOccasion(cat.occasions, today ?? smTashkentDate());
}
