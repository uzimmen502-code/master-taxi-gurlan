import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../../models/ev_charging_station.dart';
import '../../../utils/geo_hash.dart';
import '../../restaurants/domain/restaurant_models.dart';
import '../../wholesale/models/wholesale_seller.dart';
import '../domain/business_pin.dart';
import '../../../core/geo/viewport_cells.dart';
import 'business_repository.dart';

/// Камера ҳудуди (градус).
class MapBounds {
  const MapBounds({required this.south, required this.west, required this.north, required this.east});

  final double south;
  final double west;
  final double north;
  final double east;

  bool contains(double lat, double lng) => lat >= south && lat <= north && lng >= west && lng <= east;

  double get centerLat => (south + north) / 2;
  double get centerLng => (west + east) / 2;
}

class PinLoadResult {
  const PinLoadResult({required this.pins, this.failed = const {}, this.tooWide = false});

  final List<BusinessPin> pins;

  /// Ўқиб бўлмаган манбалар (масалан, EV — логин/рухсат). Бошқа манбалар барибир кўринади.
  final Set<BusinessSource> failed;

  /// Камера жуда катта ҳудудни қоплайди: катакчалар бўйича ўқилмади, фақат чекланган НАМУНА (≤400) кўрсатилади
  /// ва экран «харитани яқинлаштиринг» дейди.
  final bool tooWide;
}

/// Харита учун 4 манбани бирлаштириб ўқийди (B-2/B-3). Манба коллекциялари КЎЧИРИЛМАЙДИ: ҳар бири ўз
/// жойида қолади, шу ерда фақат ўқилади (7-банд). Кластерлаш йўқ (B-4): зичлик ҳудуд (≤ 30 катак) ва
/// [maxPins] билан чекланади.
class BusinessPinLoader {
  BusinessPinLoader({FirebaseFirestore? firestore, BusinessRepository? businesses, DateTime Function()? clock})
      : _firestore = firestore,
        _businesses = businesses,
        _clock = clock ?? DateTime.now;

  final FirebaseFirestore? _firestore;
  final BusinessRepository? _businesses;
  final DateTime Function() _clock;
  FirebaseFirestore get _db => _firestore ?? FirebaseFirestore.instance;
  BusinessRepository get _biz => _businesses ?? BusinessRepository();

  /// Сеанс кеши (аудит M8, 2026-12-07): аввал ҲАР камера ҳаракатида (pan/zoom) барча манба қайта ўқиларди —
  /// тасдиқланган Улгуржи сотувчилари (≤300), ҳар катакдан ресторанлар (30×50) ва объектлар (≤400), ≈2 000 ўқиш.
  /// Энди: катак бўйича — аввал ўқилган катак қайта сўралмайди; сотувчилар ва «катта ҳудуд» намуналари — бир марта.
  /// [cacheTtl] дан кейин ҳаммаси янгидан (харита экрани очиқ турган пайтда ҳам эскирмасин). Хато — кешланмайди.
  static const Duration cacheTtl = Duration(minutes: 5);
  DateTime? _cacheAt;
  final Map<String, List<BusinessPin>> _bizByCell = {};
  final Map<String, List<BusinessPin>> _restByCell = {};
  Future<List<BusinessPin>>? _sellers;
  Future<List<BusinessPin>>? _wideBiz;
  Future<List<BusinessPin>>? _wideRest;
  Future<List<BusinessPin>>? _wideEv;

  void _expireCache() {
    final now = _clock();
    final at = _cacheAt;
    if (at != null && now.difference(at) < cacheTtl) return;
    _cacheAt = now;
    _bizByCell.clear();
    _restByCell.clear();
    _sellers = null;
    _wideBiz = null;
    _wideRest = null;
    _wideEv = null;
  }

  /// [current] бўлса — у; йўқса [run] бошланади ва [store] орқали эслаб қолинади; хато берса — унутилади.
  Future<List<BusinessPin>> _remember(
    Future<List<BusinessPin>>? current,
    Future<List<BusinessPin>> Function() run,
    void Function(Future<List<BusinessPin>>? f) store,
    Future<List<BusinessPin>>? Function() read,
  ) {
    if (current != null) return current;
    final f = run();
    store(f);
    f.then((_) {}, onError: (Object _) {
      if (identical(read(), f)) store(null);
    });
    return f;
  }

  /// EV станциялар харитада ВАҚТИНЧА яширилган (эга, 2026-10-23: «вақтинчалик EV станцияларини ёпиб қўй, кўздан
  /// яшир»). Қайта кўрсатиш учун — `true`. Станциялар ўз модулида (EV харитаси) ўзгаришсиз; бу ерда ўқилмайди ҳам.
  static const bool showEvStations = false;

  /// Ҳар сўровда харитага чиқадиган энг кўп нуқта.
  static const int maxPins = 400;
  static const int _perCellLimit = 50;
  static const int _wholesaleLimit = 300;
  static const int _overviewBusinesses = 150;
  static const int _overviewRestaurants = 100;
  static const int _overviewEv = 200;

  Future<PinLoadResult> load(MapBounds bounds) async {
    final cells = ViewportCells.forBounds(
      south: bounds.south,
      west: bounds.west,
      north: bounds.north,
      east: bounds.east,
    );
    _expireCache();
    final failed = <BusinessSource>{};
    Future<List<BusinessPin>> guarded(BusinessSource s, Future<List<BusinessPin>> Function() run) async {
      try {
        return await run();
      } catch (e) {
        debugPrint('[BusinessPinLoader] $s: $e');
        failed.add(s);
        return const [];
      }
    }

    // Жуда катта ҳудуд (>30 катак, масалан бутун мамлакат): катакчалар бўйича ўқиб бўлмайди — ҳар манбадан
    // чекланган НАМУНА (≤400, марказга яқинлари) + «яқинлаштиринг» хабари (эга, 2026-10-23).
    if (cells == null) {
      final wide = await Future.wait([
        guarded(
            BusinessSource.business,
            () => _remember(
                  _wideBiz,
                  () async => [
                    // Блокланган объект (админ) харитада чизилмайди; `geohash4` йўқлиги уни катак сўровидан ҳам чиқаради.
                    // Фақат онлайн йўналиш — жойи йўқ, харитада чизилмайди (катак сўровига ҳам тушмайди: geohash йўқ).
                    for (final b in await _biz.fetchRecent(limit: _overviewBusinesses))
                      if (!b.isBlocked && !b.online) BusinessPin.fromBusiness(b),
                  ],
                  (f) => _wideBiz = f,
                  () => _wideBiz,
                )),
        guarded(BusinessSource.restaurant,
            () => _remember(_wideRest, _restaurantsOverview, (f) => _wideRest = f, () => _wideRest)),
        if (showEvStations)
          guarded(BusinessSource.evStation, () => _remember(_wideEv, _evOverview, (f) => _wideEv = f, () => _wideEv)),
        guarded(BusinessSource.wholesaleSeller, _sellersCached),
      ]);
      final all = <BusinessPin>[
        for (final list in wide)
          for (final p in list)
            if (bounds.contains(p.lat, p.lng)) p,
      ];
      return PinLoadResult(
        // Уланган объект ва ресторан — битта белги; ҳудуд фильтридан КЕЙИН (ташқаридаги объект ичкаридаги
        // ресторанни яширмасин), чегарадан ОЛДИН (иккита белги битта жойни эгалламасин).
        pins: capNearest(mergeLinkedRestaurantPins(all), bounds.centerLat, bounds.centerLng),
        failed: failed,
        tooWide: true,
      );
    }

    final parts = await Future.wait([
      guarded(BusinessSource.business, () => _businessesIn(cells)),
      guarded(BusinessSource.restaurant, () => _restaurants(cells)),
      if (showEvStations) guarded(BusinessSource.evStation, () => _evStations(cells)),
      guarded(BusinessSource.wholesaleSeller, _sellersCached),
    ]);

    final inView = <BusinessPin>[
      for (final list in parts)
        for (final p in list)
          if (bounds.contains(p.lat, p.lng)) p,
    ];
    return PinLoadResult(
      pins: capNearest(mergeLinkedRestaurantPins(inView), bounds.centerLat, bounds.centerLng),
      failed: failed,
    );
  }

  /// [maxPins] дан кўп бўлса — марказга энг яқинлари (аниқ ва детерминистик).
  @visibleForTesting
  static List<BusinessPin> capNearest(List<BusinessPin> pins, double lat, double lng, {int cap = maxPins}) {
    if (pins.length <= cap) return pins;
    double d2(BusinessPin p) => (p.lat - lat) * (p.lat - lat) + (p.lng - lng) * (p.lng - lng);
    final sorted = [...pins]..sort((a, b) => d2(a).compareTo(d2(b)));
    return sorted.sublist(0, cap);
  }

  /// Объектлар: фақат кешда йўқ катаклар сўралади (битта `whereIn` сўрови, аввалгидек ≤ [maxPins]). Жавоб
  /// чегарага етмаса — сўралган катаклар тўлиқ, катак бўйича эслаб қолинади; етса (кесилган) ёки бирор объект
  /// сўралган катакка тушмаса — кешланмайди (кейинги сафар яна сўралади: нуқта йўқолиб қолмасин).
  Future<List<BusinessPin>> _businessesIn(List<String> cells) async {
    final missing = [for (final c in cells) if (!_bizByCell.containsKey(c)) c];
    final extra = <BusinessPin>[];
    if (missing.isNotEmpty) {
      final rows = await _biz.fetchInCells(missing, limit: maxPins);
      final pins = [for (final b in rows) if (!b.isBlocked && !b.online) BusinessPin.fromBusiness(b)];
      final byCell = {for (final c in missing) c: <BusinessPin>[]};
      var complete = rows.length < maxPins;
      for (final p in pins) {
        final list = byCell[GeoHash.encode(p.lat, p.lng, precision: 4)];
        if (list == null) complete = false;
        list?.add(p);
      }
      if (complete) {
        _bizByCell.addAll(byCell);
      } else {
        extra.addAll(pins);
      }
    }
    final out = <BusinessPin>[];
    final seen = <String>{};
    for (final p in [for (final c in cells) ...?_bizByCell[c], ...extra]) {
      if (seen.add(p.key)) out.add(p);
    }
    return out;
  }

  Future<List<BusinessPin>> _restaurants(List<String> cells) async {
    // Индекс: (status, geohash) — `RestaurantsRepository.watchNearby` билан бир хил сўров шакли. Катак сўрови
    // ҳар сафар бир хил — аввал ўқилган катак кешдан (аудит M8).
    final missing = [for (final c in cells) if (!_restByCell.containsKey(c)) c];
    final snaps = await Future.wait([
      for (final h in missing)
        _db
            .collection('restaurants')
            .where('status', isEqualTo: 'approved')
            .orderBy('geohash')
            .startAt([h])
            .endAt(['$h~'])
            .limit(_perCellLimit)
            .get(),
    ]);
    for (var i = 0; i < missing.length; i++) {
      _restByCell[missing[i]] = [
        for (final d in snaps[i].docs)
          if (BusinessPin.fromRestaurant(Restaurant.fromDoc(d)) case final p?) p,
      ];
    }
    final out = <BusinessPin>[];
    final seen = <String>{};
    for (final c in cells) {
      for (final p in _restByCell[c] ?? const <BusinessPin>[]) {
        if (seen.add(p.key)) out.add(p);
      }
    }
    return out;
  }

  /// Улгуржи сотувчилари — ҳудудсиз рўйхат, камера ҳаракатида қайта ўқилмайди ([cacheTtl] ичида).
  Future<List<BusinessPin>> _sellersCached() => _remember(_sellers, _wholesaleSellers, (f) => _sellers = f, () => _sellers);

  /// Катта ҳудуд учун: тасдиқланган ресторанлардан чекланган намуна.
  Future<List<BusinessPin>> _restaurantsOverview() async {
    final snap = await _db
        .collection('restaurants')
        .where('status', isEqualTo: 'approved')
        .limit(_overviewRestaurants)
        .get();
    return [
      for (final d in snap.docs)
        if (BusinessPin.fromRestaurant(Restaurant.fromDoc(d)) case final p?) p,
    ];
  }

  /// Катта ҳудуд учун: фаол станциялардан чекланган намуна.
  Future<List<BusinessPin>> _evOverview() async {
    final snap = await _db
        .collection('ev_charging_stations')
        .where('isActive', isEqualTo: true)
        .limit(_overviewEv)
        .get();
    return [
      for (final d in snap.docs)
        if (BusinessPin.fromEvStation(EvChargingStation.fromDoc(d)) case final p?) p,
    ];
  }

  Future<List<BusinessPin>> _evStations(List<String> cells) async {
    final snap = await _db
        .collection('ev_charging_stations')
        .where('isActive', isEqualTo: true)
        .where('geohash4', whereIn: cells)
        .limit(maxPins)
        .get();
    return [
      for (final d in snap.docs)
        if (BusinessPin.fromEvStation(EvChargingStation.fromDoc(d)) case final p?) p,
    ];
  }

  Future<List<BusinessPin>> _wholesaleSellers() async {
    // Сотувчиларда geohash йўқ (≤ 300 та, тасдиқланган); ҳудуд фильтри `load` да.
    final snap = await _db
        .collection('wholesale_sellers')
        .where('approvalStatus', isEqualTo: WholesaleSeller.statusApproved)
        .limit(_wholesaleLimit)
        .get();
    return [
      for (final d in snap.docs)
        if (BusinessPin.fromWholesaleSeller(WholesaleSeller.fromFirestore(d)) case final p?) p,
    ];
  }
}
