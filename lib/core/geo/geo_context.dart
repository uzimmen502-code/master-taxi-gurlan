import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../service_config_holder.dart';
import 'module_geo_policy.dart';

/// Туман/вилоят жуфтлиги (ID + қисқа номлар).
@immutable
class GeoArea {
  const GeoArea({
    required this.regionId,
    required this.districtId,
    this.regionLabel = '',
    this.districtLabel = '',
  });

  static const empty = GeoArea(regionId: '', districtId: '');

  final String regionId;
  final String districtId;
  final String regionLabel;
  final String districtLabel;

  bool get isEmpty => regionId.isEmpty && districtId.isEmpty;

  /// «Гурлан, Хоразм» / «Гурлан» / «Хоразм» / ''.
  String get label {
    final d = districtLabel.trim();
    final r = regionLabel.trim();
    if (d.isEmpty) return r;
    if (r.isEmpty) return d;
    return '$d, $r';
  }

  bool sameAs(GeoArea o) => o.regionId == regionId && o.districtId == districtId;

  Map<String, dynamic> toJson() => {
        'regionId': regionId,
        'districtId': districtId,
        'regionLabel': regionLabel,
        'districtLabel': districtLabel,
      };

  factory GeoArea.fromJson(Map<String, dynamic> j) => GeoArea(
        regionId: (j['regionId'] ?? '') as String,
        districtId: (j['districtId'] ?? '') as String,
        regionLabel: (j['regionLabel'] ?? '') as String,
        districtLabel: (j['districtLabel'] ?? '') as String,
      );

  @override
  bool operator ==(Object other) =>
      other is GeoArea &&
      other.regionId == regionId &&
      other.districtId == districtId &&
      other.regionLabel == regionLabel &&
      other.districtLabel == districtLabel;

  @override
  int get hashCode => Object.hash(regionId, districtId, regionLabel, districtLabel);
}

/// Модулдаги кўриниш: даража + таянч ҳудуд.
@immutable
class GeoScope {
  const GeoScope({required this.level, required this.area, this.pinned = false});

  final GeoLevel level;
  final GeoArea area;

  /// Ҳудуд модул ичида АТАЙЛАБ танланган («Бошқа ҳудуд») — сақланади.
  /// `false` бўлса фақат даража сақланади, ҳудуд эса фаол ҳудудга
  /// эргашади (сафарда локация таклифи қабул қилинса модул ҳам ўтади).
  final bool pinned;

  /// Сўров учун: туман даражасида — туман ID, вилоятда — вилоят ID,
  /// Республикада — иккаласи ҳам бўш.
  String get districtFilter => level == GeoLevel.district ? area.districtId : '';
  String get regionFilter => level == GeoLevel.region ? area.regionId : '';

  GeoScope copyWith({GeoLevel? level, GeoArea? area, bool? pinned}) => GeoScope(
        level: level ?? this.level,
        area: area ?? this.area,
        pinned: pinned ?? this.pinned,
      );

  /// Ўзгармайдиган калит (бўлим `ValueKey`, оқим кеши).
  String get key => '${level.name}:${area.regionId}:${area.districtId}';

  Map<String, dynamic> toJson() =>
      {'level': level.name, 'area': area.toJson(), 'pinned': pinned};

  static GeoScope? fromJson(Map<String, dynamic> j) {
    final lv = GeoLevel.values.where((l) => l.name == j['level']).firstOrNull;
    final a = j['area'];
    if (lv == null || a is! Map) return null;
    return GeoScope(
      level: lv,
      area: GeoArea.fromJson(Map<String, dynamic>.from(a)),
      pinned: j['pinned'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GeoScope &&
      other.level == level &&
      other.area == area &&
      other.pinned == pinned;

  @override
  int get hashCode => Object.hash(level, area, pinned);
}

/// Фаол ҳудуд қаердан келган.
enum GeoAreaSource { home, location, manual }

/// Фойдаланувчининг ҳудуд контексти (D-GEO-1, 1-такомиллаштириш):
///
/// - **Яшаш жойи** ([home]) — профилдан (`ServiceConfigHolder`), фақат
///   Профилда ўзгаради.
/// - **Фаол ҳудуд** ([active]) — бош саҳифа тугмаси ёки локация таклифи
///   (D-GEO-12) билан танланади; профилни ЎЗГАРТИРМАЙДИ. Танланмаган
///   бўлса — яшаш жойига эргашади. Модул дарвозаси (ёқилган/ёпиқ) ШУНГА
///   қарайди (эга, 2026-10-31, «А вариант»: тепада нима ёзилган бўлса, шу ишлайди) —
///   [ServiceConfigHolder.applyActiveDistrict].
/// - **Модулдаги танлов** ([scopeFor]) — даража ва ҳудуд; қоида
///   [kModuleGeoPolicies]да (сақланади ёки йўқ).
///
/// **Устунлик (эга, 2026-11-01):** 1) GPS — телефон турган туман тепада ЎЗИ кўрсатилади
/// ([applyGps]); 2) фойдаланувчи қўлда танласа (ойнадан «Бошқа ҳудуд» ёки «Яшаш жойим») — шу
/// танлов телефон БОШҚА ТУМАНГА КЎЧГУНЧА сақланади, кейин яна GPS. GPS йўқ (рухсат/веб/аниқланмади)
/// — танлов ёки яшаш жойи. Бош экран маълумотлари шу кўрсатилган ҳудуд бўйича ([homeScopeFor]).
class GeoContext {
  GeoContext._();

  static const _kActive = 'geo_active_v1';
  static const _kScopePrefix = 'geo_scope_v1_';

  /// Қўлда танлов белгиси: `{gps: <танлов пайтидаги GPS тумани | null>}`; йўқ — танлов йўқ.
  static const _kPin = 'geo_manual_pin_v1';

  /// Фаол ҳудуд ёки модул танлови ўзгарганда.
  static final ValueNotifier<int> revision = ValueNotifier(0);

  static GeoArea? _active;
  static GeoAreaSource _activeSource = GeoAreaSource.home;
  static final Map<String, GeoScope> _scopes = {};
  static bool _loaded = false;

  /// Фойдаланувчи ҳудудни ҚЎЛДА танлаган (GPS устидан ёзмайди, телефон бошқа туманга кўчгунча).
  static bool _pinned = false;

  /// Қўлда танлов пайтидаги GPS тумани; `null` — ўшанда GPS номаълум эди (биринчи аниқлаш таянч бўлади).
  static String? _pinGps;

  /// Охирги аниқланган GPS тумани (шу сеансда).
  static String? _lastGps;

  /// Ҳудуд қўлда танланганми (UI/тест).
  static bool get isPinned => _pinned;

  /// Тест учун — яшаш жойини бериш (`ServiceConfigHolder`сиз).
  @visibleForTesting
  static GeoArea Function()? homeOverride;

  static GeoArea get home =>
      homeOverride?.call() ??
      GeoArea(
        regionId: ServiceConfigHolder.regionId,
        districtId: ServiceConfigHolder.districtId,
        regionLabel: ServiceConfigHolder.regionLabel,
        districtLabel: ServiceConfigHolder.districtLabel,
      );

  static GeoArea get active => _active ?? home;
  static GeoAreaSource get activeSource =>
      _active == null ? GeoAreaSource.home : _activeSource;

  /// Фаол ҳудуд яшаш жойидан бошқами (UI «Яшаш жойимга қайтиш»).
  static bool get isAway => _active != null && !_active!.sameAs(home);

  /// Тўлиқ юклаш: маҳаллий ҳолат ([loadLocal]) + модул дарвозаси фаол туман бўйича ([syncActiveModules] — тармоқ
  /// бўлиши мумкин). `main()` иккаласини алоҳида чақиради: биринчи кадр (splash) тармоқни кутмайди (эга 2026-12-14).
  static Future<void> load() async {
    if (_loaded) return;
    await loadLocal();
    await syncActiveModules();
  }

  /// Фақат SharedPreferences: фаол ҳудуд, қўлда танлов белгиси, модул танловлари. Тармоқ ва Firebase йўқ —
  /// splash рекламасини ҳудуд бўйича танлаш учун биринчи кадрдан олдин чақирилади.
  static Future<void> loadLocal() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kActive);
      if (raw != null && raw.isNotEmpty) {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        final a = GeoArea.fromJson(Map<String, dynamic>.from(j['area'] as Map));
        if (!a.isEmpty) {
          _active = a;
          _activeSource = GeoAreaSource.values
                  .where((s) => s.name == j['source'])
                  .firstOrNull ??
              GeoAreaSource.manual;
        }
      }
      final pin = prefs.getString(_kPin);
      if (pin != null && pin.isNotEmpty) {
        final j = jsonDecode(pin) as Map<String, dynamic>;
        _pinned = true;
        _pinGps = (j['gps'] as String?)?.trim().isNotEmpty == true ? j['gps'] as String : null;
      } else if (_active != null && _activeSource == GeoAreaSource.manual) {
        // Эски илова: қўлда танланган, белгиси йўқ — танлов сақланади, GPS таянчи кейин.
        _pinned = true;
      }
      for (final key in prefs.getKeys().where((k) => k.startsWith(_kScopePrefix))) {
        final s = prefs.getString(key);
        if (s == null || s.isEmpty) continue;
        final scope = GeoScope.fromJson(jsonDecode(s) as Map<String, dynamic>);
        if (scope != null) _scopes[key.substring(_kScopePrefix.length)] = scope;
      }
    } catch (e) {
      debugPrint('GeoContext.load: $e');
    }
    revision.value++;
  }

  /// Модул дарвозаси фаол туман бўйича ([ServiceConfigHolder.applyActiveDistrict]). Фаол туман яшаш жойидан бошқа
  /// бўлса — СЕРВЕРДАН ўқийди (`Source.server`, чегарасиз); шу пайтгача кешдаги override ишлайди, ўқилгач
  /// `ServiceConfigHolder.revision` орқали янгиланади. Firebase ва Firestore созламаси тайёр бўлгач чақирилади.
  static Future<void> syncActiveModules() =>
      ServiceConfigHolder.applyActiveDistrict(_active?.districtId ?? '');

  /// Фаол ҳудудни белгилаш. Яшаш жойи билан бир хил бўлса — «яшаш жойига
  /// эргашиш» режимига қайтади (профил ўзгарса ҳам тўғри қолади).
  static Future<void> setActive(GeoArea area, GeoAreaSource source) async {
    if (area.isEmpty || area.sameAs(home)) {
      _active = null;
    } else {
      _active = area;
      _activeSource = source;
    }
    // Қўлда танлов — GPS устидан ёзмайди (телефон бошқа туманга кўчгунча); GPS/«Ҳозирги жойим» — белги ечилади.
    if (source == GeoAreaSource.manual) {
      _pinned = true;
      _pinGps = _lastGps;
    } else if (source == GeoAreaSource.location) {
      _pinned = false;
      _pinGps = null;
    }
    await _savePin();
    revision.value++;
    // Хизматлар танланган ҳудуд бўйича (эга, 2026-10-31, «А вариант»).
    await ServiceConfigHolder.applyActiveDistrict(_active?.districtId ?? '');
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_active == null) {
        await prefs.remove(_kActive);
      } else {
        await prefs.setString(
          _kActive,
          jsonEncode({'area': _active!.toJson(), 'source': _activeSource.name}),
        );
      }
    } catch (e) {
      debugPrint('GeoContext.setActive: $e');
    }
  }

  static Future<void> resetToHome() => setActive(GeoArea.empty, GeoAreaSource.home);

  /// Ойнадан «Яшаш жойим» — бу ҳам ҚЎЛДА танлов (GPS устидан ёзмайди, телефон кўчгунча).
  static Future<void> chooseHome() => setActive(GeoArea.empty, GeoAreaSource.manual);

  /// GPS натижаси (эга, 2026-11-01): биринчи ўрин GPS, иккинчи — қўлда танлов.
  ///
  /// - [gps] `null`/бўш — ҳеч нарса ўзгармайди (танлов ёки яшаш жойи қолади).
  /// - Қўлда танлов бор ва телефон ўша туманда (ёки таянч ҳали йўқ — шу аниқлаш таянч) — танлов қолади.
  /// - Акс ҳолда (танлов йўқ ёки телефон бошқа туманга кўчган) — тепада GPS тумани.
  ///
  /// Қайтаради: фаол ҳудуд ўзгардими.
  static Future<bool> applyGps(GeoArea? gps) async {
    if (gps == null || gps.isEmpty || gps.districtId.isEmpty) return false;
    _lastGps = gps.districtId;
    if (_pinned) {
      if (_pinGps == null) {
        _pinGps = gps.districtId;
        await _savePin();
        return false;
      }
      if (_pinGps == gps.districtId) return false;
      // Телефон бошқа туманга кўчди — қўлда танлов тугади.
      _pinned = false;
      _pinGps = null;
    }
    if (gps.sameAs(active) && activeSource != GeoAreaSource.manual) {
      await _savePin();
      return false;
    }
    await setActive(gps, GeoAreaSource.location);
    return true;
  }

  static Future<void> _savePin() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_pinned) {
        await prefs.setString(_kPin, jsonEncode({'gps': _pinGps}));
      } else {
        await prefs.remove(_kPin);
      }
    } catch (e) {
      debugPrint('GeoContext.pin: $e');
    }
  }

  /// Бош экран бўлими учун (эга, 2026-11-01: «танланган (кўрсатилган) ҳудуд бўйича бош экрандаги
  /// маълумотлар»): модул ичидаги танлов ҲИСОБГА ОЛИНМАЙДИ — модул сукут даражаси + тепадаги ҳудуд.
  static GeoScope homeScopeFor(String moduleId) =>
      GeoScope(level: geoPolicyFor(moduleId).defaultLevel, area: active);

  /// Модулдаги жорий кўриниш. Сақланган танлов бўлмаса — қоидадаги сукут
  /// даража + фаол ҳудуд.
  static GeoScope scopeFor(String moduleId) {
    final policy = geoPolicyFor(moduleId);
    final saved = policy.persistSelection ? _scopes[moduleId] : _sessionScopes[moduleId];
    if (saved != null && policy.levels.contains(saved.level)) {
      return saved.pinned ? saved : saved.copyWith(area: active);
    }
    return GeoScope(level: policy.defaultLevel, area: active);
  }

  /// Сақланмайдиган модуллар (Улгуржи) — фақат экран очиқ турганда.
  static final Map<String, GeoScope> _sessionScopes = {};

  static Future<void> setScope(String moduleId, GeoScope scope) async {
    final policy = geoPolicyFor(moduleId);
    if (!policy.levels.contains(scope.level)) return;
    if (!policy.persistSelection) {
      _sessionScopes[moduleId] = scope;
      revision.value++;
      return;
    }
    _scopes[moduleId] = scope;
    revision.value++;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('$_kScopePrefix$moduleId', jsonEncode(scope.toJson()));
    } catch (e) {
      debugPrint('GeoContext.setScope: $e');
    }
  }

  /// Сақланмайдиган танловни тозалаш (экран ёпилганда — D-GEO-10: Улгуржи
  /// кейинги сафар яна «Бутун Ўзбекистон»дан очилади).
  static void clearSessionScope(String moduleId) {
    if (_sessionScopes.remove(moduleId) != null) revision.value++;
  }

  @visibleForTesting
  static void resetForTest() {
    _active = null;
    _activeSource = GeoAreaSource.home;
    _scopes.clear();
    _sessionScopes.clear();
    _loaded = false;
    _pinned = false;
    _pinGps = null;
    _lastGps = null;
    homeOverride = null;
  }
}
