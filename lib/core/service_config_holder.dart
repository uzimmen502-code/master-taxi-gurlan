import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/service_module_config.dart';
import '../repositories/service_config_repository.dart';
import 'brand_labels.dart';
import 'geo/geo_names.dart';

/// Konfiguratsiyaga asoslangan modul mavjudligi — ilova bo'ylab yagona manba.
///
/// **Baseline Global → Region Override → Service Runtime Gate**
///
///   1. `config/module_defaults` — global baseline (yangi APK moduli default OFF)
///   2. `geo_district_modules/{districtId}` — tuman override (Gurlan ≠ Urganch)
///   3. `service_area_modules/{areaId}` — ixtiyoriy MFY
///   4. Runtime gate: modul shu APK `kKnownModuleIds` da bo‘lmasa yashirin.
///
/// Ishlatish:
///   1. `main.dart` da Firebase init dan keyin `bootstrap()` (defaults + kesh).
///   2. User hujjati yuklangach `applyServiceArea(serviceAreaId)`.
class ServiceConfigHolder {
  ServiceConfigHolder._();

  static const _cacheKeyDefaults = 'svc_module_defaults';
  /// v2: faqat `manualModules` filterlangan override. Eski `svc_area_modules`
  /// toʻliq seed keshini eʼtiborsiz qoldiramiz (Baseline `hidden`ni bosmasin).
  static const _cacheKeyArea = 'svc_area_modules_v2';
  static const _cacheKeyAreaLegacy = 'svc_area_modules';
  static const _cacheKeyDistrict = 'svc_district_modules_v1';
  static const _cacheKeyAreaId = 'svc_area_id';
  static const _cacheKeyEnforce = 'svc_enforce';
  static const _cacheKeyRegionId = 'svc_region_id';
  static const _cacheKeyDistrictId = 'svc_district_id';
  static const _cacheKeyDistrictLabel = 'svc_district_label';
  static const _cacheKeyRegionLabel = 'svc_region_label';

  /// Config o'zgarganda UI yangilanishi uchun (Home grid, resume).
  static final ValueNotifier<int> revision = ValueNotifier(0);

  static void _notifyRevision() {
    revision.value++;
  }

  static final ServiceConfigRepository _repo = ServiceConfigRepository();

  static ServiceModuleConfig _defaults = ServiceModuleConfig.empty;
  static ServiceModuleConfig _districtOverride = ServiceModuleConfig.empty;
  static ServiceModuleConfig _areaOverride = ServiceModuleConfig.empty;
  static String _serviceAreaId = '';

  /// Hisobot denormalizatsiyasi uchun (order/trip hujjatlariga bosiladi).
  static String _regionId = '';
  static String _districtId = '';

  /// UI kontekst: qisqa tuman nomi (`Гурлан`), bo'sh bo'lsa BrandTitle yashiradi.
  static String _districtLabel = '';

  /// UI kontekst: viloyat nomi (`Хоразм`) — bosh sahifadagi hudud tugmasi
  /// «туман, вилоят» ko'rinishida ko'rsatadi.
  static String _regionLabel = '';

  /// Gating yoqilganmi. `false` (default) → hamma modul enabled (hozirgi holat).
  static bool _enforce = false;

  static bool get enforced => _enforce;

  /// Barcha ma'lum modullar enabled — konfig umuman bo'lmagandagi tayanch.
  static final ServiceModuleConfig _fallback =
      ServiceModuleConfig.allEnabled(kKnownModuleIds);

  /// Фаол (бош экран тепасида танланган) туман — яшаш жойидан бошқа бўлса.
  /// Эга қарори (2026-10-31, «А вариант»): хизматлар (модул дарвозаси) ТАНЛАНГАН ҳудуд бўйича —
  /// гурланлик Тошкентга борса Тошкент хизматларини кўради; тепада нима ёзилган бўлса, шу ишлайди.
  /// Яшаш жойи (профил) ўзгармайди: ёрлиқлар ва ҳисобот муҳри ([reportStamp]) ундан.
  static String _activeDistrictId = '';
  static ServiceModuleConfig _activeDistrictOverride = ServiceModuleConfig.empty;
  static const _cacheKeyActiveDistrict = 'svc_active_district_v1';
  static const _cacheKeyActiveDistrictModules = 'svc_active_district_modules_v1';

  /// Сервер модул дарвозаси учун (эга, 2026-10-31: «серверни ҳам мослаштир»): яратиш
  /// callable'ларига қўшиладиган майдон — модуллар ҳисобланаётган туман. Бўш бўлса — йўқ
  /// (сервер профил туманини олади, эски APK'лар каби).
  static Map<String, String> get moduleGeoField {
    final id = _away ? _activeDistrictId : _districtId;
    return id.isEmpty ? const {} : {'geoDistrictId': id};
  }

  /// Модуллар фаол туман бўйича ҳисобланяптими (яшаш жойидан бошқа туман танланган).
  static bool get _away =>
      _activeDistrictId.isNotEmpty && _activeDistrictId != _districtId;

  /// Joriy yakuniy konfig: Baseline → tuman override → MFY override.
  /// Фаол туман яшаш жойидан бошқа бўлса — ўша туман override'и (МФЙ override'и яшаш
  /// жойига тегишли, шунинг учун у ҳолда қўлланмайди).
  static ServiceModuleConfig get effective {
    final base = _defaults.modules.isEmpty
        ? (_enforce ? ServiceModuleConfig.empty : _fallback)
        : _defaults;
    if (_away) return base.merge(_activeDistrictOverride);
    return base.merge(_districtOverride).merge(_areaOverride);
  }

  /// [GeoContext] фаол ҳудуди ўзгарганда чақирилади. Бўш ёки яшаш жойи билан бир хил —
  /// модуллар яна яшаш жойи бўйича. Кеш: илова қайта очилганда тармоқсиз дарров тўғри.
  static Future<void> applyActiveDistrict(String districtId) async {
    final id = districtId.trim();
    final before = _uiFingerprint();
    if (id.isEmpty || id == _districtId) {
      _activeDistrictId = '';
      _activeDistrictOverride = ServiceModuleConfig.empty;
    } else {
      if (id != _activeDistrictId) _activeDistrictOverride = ServiceModuleConfig.empty;
      _activeDistrictId = id;
      try {
        _activeDistrictOverride = await _repo.fetchDistrictModules(id);
      } catch (e, st) {
        // Ўқилмаса — охирги маълум (кешдаги) override қолади.
        debugPrint('ServiceConfigHolder.applyActiveDistrict: $e\n$st');
      }
    }
    await _saveActiveToCache();
    if (_uiFingerprint() != before) _notifyRevision();
  }

  static Future<void> _saveActiveToCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKeyActiveDistrict, _activeDistrictId);
      await prefs.setStringList(
          _cacheKeyActiveDistrictModules, _encode(_activeDistrictOverride.toCacheMap()));
    } catch (_) {}
  }

  /// Service Runtime Gate.
  ///
  /// - APK da yo‘q modul hech qachon ochilmaydi.
  /// - Firestore qatlamida yo‘q yangi APK moduli hech qachon ON bo‘lmaydi.
  /// - `enforce=false` kill-switch: faqat **allaqachon config’dagi** modullarni
  ///   ochadi; yangi X moduli baribir hidden.
  /// - Istisno: [kModulesOpenWhenUnset] (эга 2026-12-06, «Суғурта») — созлама ҳеч қайси қатламда йўқ бўлса
  ///   `enabled` ([unsetModuleStatus]): модул ID олгунча ўз сервер босқичи билан ишлаган, яширилиб қолмасин.
  static ModuleStatus statusOf(String moduleId) {
    if (!kKnownModuleIds.contains(moduleId)) return ModuleStatus.hidden;
    if (!_enforce) {
      if (!_isConfigured(moduleId)) return unsetModuleStatus(moduleId);
      return ModuleStatus.enabled;
    }
    return effective.statusOf(moduleId, fallback: unsetModuleStatus(moduleId));
  }

  static bool _isConfigured(String moduleId) =>
      _defaults.modules.containsKey(moduleId) ||
      _districtOverride.modules.containsKey(moduleId) ||
      _areaOverride.modules.containsKey(moduleId);

  static bool isVisible(String moduleId) => statusOf(moduleId).isVisible;
  static bool isOpenable(String moduleId) => statusOf(moduleId).isOpenable;

  static String get serviceAreaId => _serviceAreaId;
  static String get regionId => _regionId;
  static String get districtId => _districtId;
  static String get districtLabel => _districtLabel;
  static String get regionLabel => _regionLabel;

  /// Bosh sahifadagi hudud tugmasi uchun: «Гурлан, Хоразм» / «Гурлан» / ''.
  /// Bo'sh qaytsa UI «Ҳудудни танланг» deb ko'rsatadi.
  static String get geoLabel {
    final d = _districtLabel.trim();
    final r = _regionLabel.trim();
    if (d.isEmpty) return r;
    if (r.isEmpty) return d;
    return '$d, $r';
  }

  /// Order/trip hujjatlariga bosiladigan hisobot muhri (faqat boʻsh emaslar).
  /// Xizmat mavjudligiga taʼsir qilmaydi — faqat hisobot/dashboard uchun.
  static Map<String, dynamic> reportStamp() => {
        if (_regionId.isNotEmpty) 'regionId': _regionId,
        if (_districtId.isNotEmpty) 'districtId': _districtId,
        if (_serviceAreaId.isNotEmpty) 'serviceAreaId': _serviceAreaId,
      };

  /// Faqat SharedPreferences keshidan tiklash — Firestore'siz, cold-start uchun tez.
  static Future<void> loadCacheOnly() async {
    await _loadFromCache();
    _notifyRevision();
  }

  /// Startda: keshdan tez tiklash + `config/module_defaults` ni yangilash.
  /// Kesh'da serviceAreaId bo'lsa (qaytgan foydalanuvchi) — override ham yangilanadi.
  /// UI revision — faqat ko‘rinadigan holat o‘zgaganda (ortiqcha rebuild yo‘q).
  static Future<void> bootstrap() async {
    final before = _uiFingerprint();
    await _loadFromCache();
    // Eski seed area keshini Baseline ustidan bosmasin — yangi fetch
    // kelgunicha faqat defaults ishlaydi.
    _areaOverride = ServiceModuleConfig.empty;
    _districtOverride = ServiceModuleConfig.empty;
    try {
      final res = await _repo.fetchModuleDefaults();
      _defaults = res.config;
      _enforce = res.enforce;
      await _saveDefaultsToCache();
    } catch (e, st) {
      // Tarmoq xatosida keshdagi defaults/enforce saqlanadi (enforce=false
      // qilib hamma modulni ochib yubormaymiz).
      debugPrint('ServiceConfigHolder.bootstrap: $e\n$st');
    }
    if (_districtId.isNotEmpty) {
      await _loadDistrictOverride(_districtId);
    }
    if (_activeDistrictId.isNotEmpty && _activeDistrictId != _districtId) {
      try {
        _activeDistrictOverride = await _repo.fetchDistrictModules(_activeDistrictId);
        await _saveActiveToCache();
      } catch (e, st) {
        debugPrint('ServiceConfigHolder.bootstrap(active): $e\n$st');
      }
    }
    if (_serviceAreaId.isNotEmpty) {
      try {
        _areaOverride = await _repo.fetchServiceAreaModules(_serviceAreaId);
      } catch (e, st) {
        debugPrint('ServiceConfigHolder.bootstrap(area): $e\n$st');
      }
    }
    await _saveAreaToCache();
    if ((_districtId.isNotEmpty && _districtLabel.isEmpty) ||
        (_regionId.isNotEmpty && _regionLabel.isEmpty)) {
      await _resolveDistrictLabel(_districtId);
      await _resolveRegionLabel(_regionId);
      await _saveAreaToCache();
    }
    if (_uiFingerprint() != before) {
      _notifyRevision();
    }
  }

  /// Home / gate UI uchun barqaror imprint — o‘zgarish bo‘lmasa rebuild yo‘q.
  static String _uiFingerprint() {
    final eff = effective;
    final b = StringBuffer()
      ..write(_enforce)
      ..write('|')
      ..write(_away ? _activeDistrictId : '')
      ..write('|')
      ..write(_serviceAreaId)
      ..write('|')
      ..write(_districtLabel)
      ..write('|')
      ..write(_regionLabel)
      ..write('|');
    for (final id in kKnownModuleIds) {
      // «Созлама йўқ» ва «hidden» [kModulesOpenWhenUnset] учун фарқли — фарқ сезилсин (UI янгилансин).
      b
        ..write(id)
        ..write(':')
        ..write(eff.modules.containsKey(id) ? eff.statusOf(id).wire : 'unset')
        ..write(';');
    }
    return b.toString();
  }

  /// User serviceAreaId ma'lum bo'lgach — MFY override yuklash.
  /// region/district hisobot muhri uchun ServiceArea hujjatidan olinadi.
  static Future<void> applyServiceArea(String? serviceAreaId) async {
    final id = (serviceAreaId ?? '').trim();
    if (id.isEmpty) {
      _serviceAreaId = '';
      _regionId = '';
      _districtId = '';
      _districtLabel = '';
      _regionLabel = '';
      _districtOverride = ServiceModuleConfig.empty;
      _areaOverride = ServiceModuleConfig.empty;
      await _saveAreaToCache();
      _notifyRevision();
      return;
    }
    _serviceAreaId = id;
    try {
      _areaOverride = await _repo.fetchServiceAreaModules(id);
      final area = await _repo.fetchServiceArea(id);
      if (area != null) {
        _regionId = area.regionId;
        _districtId = area.districtId;
        await _resolveDistrictLabel(area.districtId);
        await _resolveRegionLabel(area.regionId);
        await _loadDistrictOverride(area.districtId);
      } else {
        _districtOverride = ServiceModuleConfig.empty;
      }
      await _saveAreaToCache();
    } catch (e, st) {
      debugPrint('ServiceConfigHolder.applyServiceArea: $e\n$st');
      _districtOverride = ServiceModuleConfig.empty;
      _areaOverride = ServiceModuleConfig.empty;
      await _saveAreaToCache();
    }
    _notifyRevision();
  }

  /// region/district/area barchasi ma'lum bo'lganda (onboarding/manzil) —
  /// qo'shimcha fetch'siz to'g'ridan-to'g'ri qo'llash.
  static Future<void> applyGeo({
    required String regionId,
    required String districtId,
    required String serviceAreaId,
  }) async {
    final id = serviceAreaId.trim();
    _serviceAreaId = id;
    _regionId = regionId.trim();
    _districtId = districtId.trim();
    await _loadDistrictOverride(_districtId);
    if (id.isEmpty) {
      _areaOverride = ServiceModuleConfig.empty;
    } else {
      try {
        _areaOverride = await _repo.fetchServiceAreaModules(id);
      } catch (e, st) {
        debugPrint('ServiceConfigHolder.applyGeo: $e\n$st');
      }
    }
    await _resolveDistrictLabel(_districtId);
    await _resolveRegionLabel(_regionId);
    await _saveAreaToCache();
    _notifyRevision();
  }

  static Future<void> _loadDistrictOverride(String districtId) async {
    final id = districtId.trim();
    if (id.isEmpty) {
      _districtOverride = ServiceModuleConfig.empty;
      return;
    }
    try {
      _districtOverride = await _repo.fetchDistrictModules(id);
    } catch (e, st) {
      debugPrint('ServiceConfigHolder._loadDistrictOverride: $e\n$st');
      _districtOverride = ServiceModuleConfig.empty;
    }
  }

  static Future<void> _resolveRegionLabel(String regionId) async {
    final id = regionId.trim();
    if (id.isEmpty) {
      _regionLabel = '';
      return;
    }
    try {
      final region = await _repo.fetchRegion(id);
      if (region != null) GeoNames.remember(regions: [region]);
      _regionLabel = region?.displayName.trim() ?? '';
    } catch (e, st) {
      debugPrint('ServiceConfigHolder._resolveRegionLabel: $e\n$st');
    }
  }

  static Future<void> _resolveDistrictLabel(String districtId) async {
    final id = districtId.trim();
    if (id.isEmpty) {
      _districtLabel = '';
      return;
    }
    try {
      final district = await _repo.fetchDistrict(id);
      if (district != null) GeoNames.remember(districts: [district]);
      final raw = district?.displayName.trim() ?? '';
      _districtLabel =
          raw.isEmpty ? '' : BrandLabels.shortDistrictName(raw);
    } catch (e, st) {
      debugPrint('ServiceConfigHolder._resolveDistrictLabel: $e\n$st');
    }
  }

  static Future<void> _loadFromCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // Eski toʻliq seed kesh — olib tashlash (v2 faqat manual).
      if (prefs.containsKey(_cacheKeyAreaLegacy)) {
        await prefs.remove(_cacheKeyAreaLegacy);
      }
      _defaults = ServiceModuleConfig.fromCacheMap(
        _decode(prefs.getStringList(_cacheKeyDefaults)),
      );
      _areaOverride = ServiceModuleConfig.fromCacheMap(
        _decode(prefs.getStringList(_cacheKeyArea)),
      );
      _districtOverride = ServiceModuleConfig.fromCacheMap(
        _decode(prefs.getStringList(_cacheKeyDistrict)),
      );
      _serviceAreaId = prefs.getString(_cacheKeyAreaId) ?? '';
      _regionId = prefs.getString(_cacheKeyRegionId) ?? '';
      _districtId = prefs.getString(_cacheKeyDistrictId) ?? '';
      _districtLabel = prefs.getString(_cacheKeyDistrictLabel) ?? '';
      _regionLabel = prefs.getString(_cacheKeyRegionLabel) ?? '';
      _enforce = prefs.getBool(_cacheKeyEnforce) ?? false;
      _activeDistrictId = prefs.getString(_cacheKeyActiveDistrict) ?? '';
      _activeDistrictOverride = ServiceModuleConfig.fromCacheMap(
        _decode(prefs.getStringList(_cacheKeyActiveDistrictModules)),
      );
    } catch (_) {}
  }

  static Future<void> _saveDefaultsToCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
          _cacheKeyDefaults, _encode(_defaults.toCacheMap()));
      await prefs.setBool(_cacheKeyEnforce, _enforce);
    } catch (_) {}
  }

  static Future<void> _saveAreaToCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
          _cacheKeyArea, _encode(_areaOverride.toCacheMap()));
      await prefs.setStringList(
          _cacheKeyDistrict, _encode(_districtOverride.toCacheMap()));
      await prefs.setString(_cacheKeyAreaId, _serviceAreaId);
      await prefs.setString(_cacheKeyRegionId, _regionId);
      await prefs.setString(_cacheKeyDistrictId, _districtId);
      await prefs.setString(_cacheKeyDistrictLabel, _districtLabel);
      await prefs.setString(_cacheKeyRegionLabel, _regionLabel);
    } catch (_) {}
  }

  /// `moduleId → wire` xaritasini `["id=wire", ...]` sifatida saqlash.
  static List<String> _encode(Map<String, String> map) =>
      [for (final e in map.entries) '${e.key}=${e.value}'];

  static Map<String, String> _decode(List<String>? raw) {
    if (raw == null) return const {};
    final out = <String, String>{};
    for (final line in raw) {
      final i = line.indexOf('=');
      if (i <= 0) continue;
      out[line.substring(0, i)] = line.substring(i + 1);
    }
    return out;
  }

  @visibleForTesting
  static void setForTest({
    ServiceModuleConfig? defaults,
    ServiceModuleConfig? districtOverride,
    ServiceModuleConfig? areaOverride,
    String serviceAreaId = '',
    String regionId = '',
    String districtId = '',
    String districtLabel = '',
    String regionLabel = '',
    bool enforce = false,
    String activeDistrictId = '',
    ServiceModuleConfig? activeDistrictOverride,
  }) {
    _activeDistrictId = activeDistrictId;
    _activeDistrictOverride = activeDistrictOverride ?? ServiceModuleConfig.empty;
    _defaults = defaults ?? ServiceModuleConfig.empty;
    _districtOverride = districtOverride ?? ServiceModuleConfig.empty;
    _areaOverride = areaOverride ?? ServiceModuleConfig.empty;
    _serviceAreaId = serviceAreaId;
    _regionId = regionId;
    _districtId = districtId;
    _districtLabel = districtLabel;
    _regionLabel = regionLabel;
    _enforce = enforce;
  }

  @visibleForTesting
  static void resetForTest() {
    _activeDistrictId = '';
    _activeDistrictOverride = ServiceModuleConfig.empty;
    _defaults = ServiceModuleConfig.empty;
    _districtOverride = ServiceModuleConfig.empty;
    _areaOverride = ServiceModuleConfig.empty;
    _serviceAreaId = '';
    _regionId = '';
    _districtId = '';
    _districtLabel = '';
    _regionLabel = '';
    _enforce = false;
  }
}
