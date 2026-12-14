import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/geo/geo_districts_cache.dart';
import '../../../core/geo/geo_names.dart';
import '../../../core/geo/ring_query.dart';
import '../../../core/service_config_holder.dart';
import '../../../core/utils/ttl_cache.dart';
import '../../../models/geo_area.dart' show GeoDistrict;
import '../../../repositories/service_config_repository.dart';
import '../../tv_market/models/tv_shop.dart';
import 'market_search.dart';

/// Бозор экранидаги сервер филтри: бозор + (ихтиёрий) бўлим + «Импорт».
/// Нарх филтри — КЛИЕНТДА (юкланган саҳифалар устида; сервер индекси кўпаймаслиги учун).
@immutable
class MarketFilter {
  const MarketFilter({required this.market, this.category = '', this.importedOnly = false});

  final String market;

  /// Бўш — «Барчаси».
  final String category;
  final bool importedOnly;

  /// Ҳалқа сўровидаги қўшимча тенглик филтрлари (`status == 'active'` ва туман — [firestoreRingFetcher]да).
  Map<String, Object> get equals => {
        'market': market,
        if (category.isNotEmpty) 'category': category,
        if (importedOnly) 'imported': true,
      };

  @override
  bool operator ==(Object other) =>
      other is MarketFilter &&
      other.market == market &&
      other.category == category &&
      other.importedOnly == importedOnly;

  @override
  int get hashCode => Object.hash(market, category, importedOnly);
}

/// Бозор эълонлари манбаи (тестда алмаштирилади).
abstract class MarketListingSource {
  RingFetcher<TvShopItem> fetcher(MarketFilter filter);
  Future<List<String>> districtsOf(String regionId);

  /// Сервер қидируви (searchTokens, энг янгиси олдин) — [MarketSearchRequest].
  Future<MarketSearchPage> search(MarketSearchRequest request, {Object? startAfter});
}

class FirestoreMarketListingSource implements MarketListingSource {
  FirestoreMarketListingSource({FirebaseFirestore? db}) : _db = db ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _col => _db.collection('tv_shop_items');

  @override
  RingFetcher<TvShopItem> fetcher(MarketFilter filter) {
    final raw = firestoreRingFetcher(collection: _col, equals: filter.equals);
    return (districtIds, startAfter, limit) async {
      final res = await raw(districtIds, startAfter, limit);
      final items = <TvShopItem>[];
      for (final d in res.items) {
        try {
          items.add(TvShopItem.fromFirestore(d));
        } catch (e) {
          // Бузилган ҳужжат рўйхатни тўхтатмасин (диагностика — фақат лог).
          debugPrint('[MarketListings] skip ${d.id}: $e');
        }
      }
      return RingFetchResult(items, res.cursor);
    };
  }

  @override
  Future<List<String>> districtsOf(String regionId) => GeoDistrictsCache.districtIdsOf(regionId);

  @override
  Future<MarketSearchPage> search(MarketSearchRequest request, {Object? startAfter}) =>
      fetchMarketSearchPage(_col, request, startAfter: startAfter);
}

/// Ҳалқа кешининг калити: филтр + бўлак туманлари + сўралган чегара.
typedef MarketRingKey = ({MarketFilter filter, String districts, int limit});

/// Ҳалқа сўровлари сеанс кеши (тезлик аудити 12-14, P1; эга 2026-12-15).
///
/// Аввал таб/чип алмашганда ёки бозор қайта очилганда ҳамма ҳалқа сўровлари қайтадан кетарди (сийрак бозорда
/// 15 тагача). Энди БИРИНЧИ саҳифалар (курсорсиз) филтр ва туман бўлаги бўйича [ttl] давомида хотирада —
/// пейжер айнан шу чақириқларни такрорлагани учун қайта очилиш ва чипга қайтиш сўровсиз. Кейинги саҳифалар
/// (фойдаланувчи айлантирганда) ва қидирув — кешсиз, ҳар доим сервердан.
class CachedMarketListingSource implements MarketListingSource {
  CachedMarketListingSource(this._inner, {TtlCache<MarketRingKey, RingFetchResult<TvShopItem>>? cache})
      : _cache = cache ?? shared;

  /// Уй тасмаси кеши (`HomeShopFeed.ttl`) билан бир хил ойна.
  static const ttl = Duration(minutes: 2);

  static final shared = TtlCache<MarketRingKey, RingFetchResult<TvShopItem>>(ttl: ttl, maxEntries: 128);

  /// Бозорга маҳсулот қўшилгач — шу бозорнинг кешланган саҳифалари ўчирилади.
  static void invalidateMarket(String market, {TtlCache<MarketRingKey, RingFetchResult<TvShopItem>>? cache}) =>
      (cache ?? shared).invalidateWhere((k) => k.filter.market == market);

  final MarketListingSource _inner;
  final TtlCache<MarketRingKey, RingFetchResult<TvShopItem>> _cache;

  @override
  RingFetcher<TvShopItem> fetcher(MarketFilter filter) {
    final raw = _inner.fetcher(filter);
    return (districtIds, startAfter, limit) {
      if (startAfter != null) return raw(districtIds, startAfter, limit);
      return _cache.get(
        (filter: filter, districts: districtIds.join(','), limit: limit),
        () => raw(districtIds, null, limit),
      );
    };
  }

  @override
  Future<List<String>> districtsOf(String regionId) => _inner.districtsOf(regionId);

  @override
  Future<MarketSearchPage> search(MarketSearchRequest request, {Object? startAfter}) =>
      _inner.search(request, startAfter: startAfter);
}

/// Эълон туманининг вилояти (`regionId` майдони учун). Тартиб: профил тумани → фаол ҳудуд → `geo_districts/{id}`
/// (битта ўқиш). Аниқланмаса — бўш (майдон ёзилмайди; rules ихтиёрий).
Future<String> resolveRegionIdForDistrict(
  String districtId, {
  Future<GeoDistrict?> Function(String id)? fetchDistrict,
}) async {
  final id = districtId.trim();
  if (id.isEmpty) return '';
  if (id == ServiceConfigHolder.districtId && ServiceConfigHolder.regionId.isNotEmpty) {
    return ServiceConfigHolder.regionId;
  }
  final active = GeoContext.active;
  if (id == active.districtId && active.regionId.isNotEmpty) return active.regionId;
  try {
    final d = await (fetchDistrict ?? ServiceConfigRepository().fetchDistrict)(id);
    if (d != null) GeoNames.remember(districts: [d]);
    return d?.regionId.trim() ?? '';
  } catch (e) {
    debugPrint('[MarketListings] region of $id: $e');
    return '';
  }
}
