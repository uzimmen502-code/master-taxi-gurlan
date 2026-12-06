import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

import '../../../core/geo/geo_context.dart';
import '../../../core/geo/geo_districts_cache.dart';
import '../../../core/geo/geo_query.dart';
import '../../../core/geo/module_geo_policy.dart';
import '../../../core/utils/catalog_search.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/merged_stream.dart';
import '../../../services/market_ad_service.dart';
import '../models/ad_model.dart';
import '../services/ads_storage_service.dart';
import '../utils/ad_search_text.dart';

/// Firestore access for cheap product ads (`ads` + `type: cheap_product`).
class AdsRepository {
  AdsRepository({
    FirebaseFirestore? firestore,
    AdsStorageService? storage,
  })  : _db = firestore ?? FirebaseFirestore.instance,
        _storage = storage ?? AdsStorageService();

  final FirebaseFirestore _db;
  final AdsStorageService _storage;

  static const maxActivePerUser = 5000;
  static const feedLimit = 200;
  static const searchLimit = 100;

  CollectionReference<Map<String, dynamic>> get _col =>
      _db.collection('ads');

  Query<Map<String, dynamic>> _cheapQuery() =>
      _col.where('type', isEqualTo: AdModel.typeKey);

  List<String> _ownerAliases(String uid) {
    return phoneAliases(uid)
        .map(phoneDigits)
        .where((p) => p.length >= 9)
        .toSet()
        .take(10)
        .toList(growable: false);
  }

  /// Янги эълон — CF `submitMarketAd` (auth + phone=token + лимитлар).
  ///
  /// [districtId] — МАҲСУЛОТ қаерда (сотувчи қаерда яшаши эмас). Бўш
  /// узатилса сервер эски хулққа қайтади: эга профилидан олади
  /// (`ownerGeoStamp`).
  Future<String> createAd({
    required String title,
    required String description,
    required int price,
    required String sellerName,
    required List<String> imageUrls,
    String districtId = '',
    String regionId = '',
    String requestId = '',
  }) {
    return MarketAdService.submitAd(
      title: title,
      description: description,
      price: price,
      sellerName: sellerName,
      imageUrls: imageUrls,
      districtId: districtId,
      regionId: regionId,
      requestId: requestId,
    );
  }

  Future<void> updateAd(String adId, Map<String, dynamic> data) async {
    if (adId.isEmpty) return;
    final patch = Map<String, dynamic>.from(data);
    patch.remove('phone');
    patch.remove('ownerId');
    final touchesText =
        patch.containsKey('title') || patch.containsKey('description');
    if (touchesText) {
      var title = patch['title'] as String?;
      var description = patch['description'] as String?;
      if (title == null || description == null) {
        final snap = await _col.doc(adId).get();
        final d = snap.data() ?? const <String, dynamic>{};
        title ??= (d['title'] as String?) ?? '';
        description ??= (d['description'] as String?) ?? '';
      }
      patch['titleLower'] = title.toLowerCase();
      patch['searchTokens'] = AdSearchText.buildTokens(title, description);
    }
    patch['updatedAt'] = FieldValue.serverTimestamp();
    await _col.doc(adId).update(patch);
  }

  Future<void> deleteAd(String adId) async {
    if (adId.isEmpty) return;
    final snap = await _col.doc(adId).get();
    if (!snap.exists) return;
    final ad = AdModel.fromFirestore(snap);
    await _col.doc(adId).delete();
    if (ad.imageUrls.isNotEmpty) {
      await _storage.deleteAdImages(
        ownerId: ad.ownerId,
        imageUrls: ad.imageUrls,
      );
    }
  }

  Future<void> requestRepublish(String adId) async {
    await updateAd(adId, {'status': 'pending'});
  }

  Future<void> deactivateAd(String adId) async {
    await updateAd(adId, {'status': 'inactive'});
  }

  Future<void> incrementViews(String adId) async {
    if (adId.isEmpty) return;
    await _col.doc(adId).update({
      'views': FieldValue.increment(1),
    });
  }

  Future<void> submitComplaint({
    required String adId,
    required String reason,
  }) {
    return MarketAdService.submitComplaint(adId: adId, reason: reason);
  }

  Stream<List<AdModel>> getActiveAds({int limit = feedLimit}) {
    return _cheapQuery()
        .where('status', isEqualTo: 'active')
        .orderBy('publishedAt', descending: true)
        .limit(limit)
        .snapshots()
        .map(
          (snap) => snap.docs.map(AdModel.fromFirestore).toList(),
        );
  }

  static int _newestFirst(AdModel a, AdModel b) {
    final ap = a.publishedAt?.millisecondsSinceEpoch ?? 0;
    final bp = b.publishedAt?.millisecondsSinceEpoch ?? 0;
    return bp.compareTo(ap);
  }

  /// Ҳудуд даражаси бўйича фаол эълонлар (D-GEO-1, 2-такомиллаштириш):
  /// туман → вилоят (туманлари `in`) → Республика. Сервер филтри; ҳудудсиз
  /// эски эълонлар туман/вилоятда ҳам кўринади (backfill'гача).
  /// Индекс: `ads (type, status, districtId, publishedAt↓)`.
  Stream<List<AdModel>> watchScoped(GeoScope scope, {int limit = feedLimit}) {
    return geoScopedStream<AdModel>(
      scope: scope,
      nation: () => getActiveAds(limit: limit),
      byDistricts: (ids) => _cheapQuery()
          .where('status', isEqualTo: 'active')
          .where('districtId', whereIn: ids)
          .orderBy('publishedAt', descending: true)
          .limit(limit)
          .snapshots()
          .map((s) => s.docs.map(AdModel.fromFirestore).toList()),
      legacy: () => Stream.fromFuture(_legacyUnstamped()),
      idOf: (a) => a.id,
      compare: _newestFirst,
      limit: limit,
    );
  }

  /// Ҳудудсиз эски эълонлар (backfill'гача, `backfill_ads_district.js`; янгиларига ҳудуд `ownerGeoStamp` билан
  /// ёзилади) — энг янги 60 та фаол эълон ичидан. Аввал бу ҲАР очилишда (ва бош саҳифа бўлимининг ҳар «яна»
  /// юкланишида) алоҳида real-time listener эди: 60 ўқиш + мамлакатдаги ҳар янги эълонда қайта ўқиш (аудит 12-07).
  /// Энди — бир марталик ўқиш, сессияда [_legacyTtl] давомида кеш; хато → бўш (асосий рўйхат тўсилмайди).
  static const _legacyTtl = Duration(minutes: 10);
  static ({DateTime at, List<AdModel> list})? _legacyCache;
  static Future<List<AdModel>>? _legacyInFlight;

  @visibleForTesting
  static void resetLegacyCacheForTest() {
    _legacyCache = null;
    _legacyInFlight = null;
  }

  /// Соф: энг янги фаол эълонлардан ҳудудсизлари.
  @visibleForTesting
  static List<AdModel> unstampedOnly(List<AdModel> ads) =>
      ads.where((a) => a.districtId.trim().isEmpty).toList(growable: false);

  Future<List<AdModel>> _legacyUnstamped() {
    final c = _legacyCache;
    if (c != null && DateTime.now().difference(c.at) < _legacyTtl) return Future.value(c.list);
    return _legacyInFlight ??= _cheapQuery()
        .where('status', isEqualTo: 'active')
        .orderBy('publishedAt', descending: true)
        .limit(60)
        .get()
        .then((snap) {
          final list = unstampedOnly(snap.docs.map(AdModel.fromFirestore).toList());
          _legacyCache = (at: DateTime.now(), list: list);
          return list;
        })
        .catchError((Object e) {
          debugPrint('[Ads] ADS_LEGACY_LOAD_FAILED: $e');
          return const <AdModel>[];
        })
        .whenComplete(() => _legacyInFlight = null);
  }

  /// Қидирув ҳудуд ичида: қидирилмаса — [watchScoped]; қидирилса —
  /// токен ҳовузи ҳудуд бўйича клиентда торайтирилади.
  Stream<List<AdModel>> searchScoped(String query, GeoScope scope) {
    final q = query.trim();
    if (q.isEmpty) return watchScoped(scope, limit: searchLimit);
    final regionIds = scope.level == GeoLevel.region
        ? GeoDistrictsCache.districtIdsOf(scope.area.regionId)
        : Future.value(const <String>[]);
    return Stream.fromFuture(regionIds).asyncExpand((ids) {
      final set = ids.toSet();
      return searchActiveAds(q).map(
        (l) => l.where((a) => inGeoScope(a.districtId, scope, set)).toList(),
      );
    });
  }

  /// Қидирув учун СЕРВЕР томонда торайтирилган ҳовуз.
  ///
  /// Аввал қидирув доим `getActiveAds(limit: 200)` устида ишларди, яъни
  /// 200 тадан эски фаол эълон қидирувда ЖИМГИНА топилмай қоларди
  /// (аудит, 2026-09-27: ҳозир 46 та фаол эълон бор, шунинг учун ҳали
  /// сезилмайди — 200 дан ошганда бошланарди).
  ///
  /// Энди биринчи сўз `searchTokens` бўйича серверда филтрланади. Токенлар
  /// кирилл ва лотин вариантини ҳам сақлайди (`buildMarketSearchTokens`,
  /// CF), шунинг учун ёзув тури муҳим эмас. Топилганлар устида эски
  /// каталог қидируви (AND + релевантлик) ўзгаришсиз ишлайверади.
  ///
  /// Эски эълонларда `searchTokens` бўлмаслиги мумкин — ўшанда бу оқим
  /// уларни топмайди, шунинг учун қуйида у эски ҳовуз билан бирлашади.
  Stream<List<AdModel>> _searchPool(String q) {
    final token = CatalogSearch.normalize(q)
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 2)
        .firstOrNull;
    final recent = getActiveAds(limit: feedLimit);
    if (token == null) return recent;

    final byToken = _cheapQuery()
        .where('status', isEqualTo: 'active')
        .where('searchTokens', arrayContains: token)
        .limit(searchLimit)
        .snapshots()
        .map((s) => s.docs.map(AdModel.fromFirestore).toList());

    return mergeListStreams(byToken, recent, idOf: (a) => a.id);
  }

  /// Фаол эълонлар: каталог қидируви (AND + кирилл/лотин) + релевантлик.
  Stream<List<AdModel>> searchActiveAds(
    String query, {
    int limit = searchLimit,
  }) {
    final q = query.trim();
    final pool = q.isEmpty ? getActiveAds(limit: limit) : _searchPool(q);
    return pool.map((ads) {
      var list = ads.where((ad) {
        return CatalogSearch.matches(q, [
          ad.title,
          ad.description,
          '${ad.price}',
          ad.sellerName,
          ...ad.searchTokens,
        ]);
      }).toList();

      list.sort((a, b) {
        if (CatalogSearch.normalize(q).isNotEmpty) {
          final byScoreDesc = CatalogSearch.score(
            q,
            title: b.title,
            extra: [b.description, '${b.price}', ...b.searchTokens],
          ).compareTo(CatalogSearch.score(
            q,
            title: a.title,
            extra: [a.description, '${a.price}', ...a.searchTokens],
          ));
          if (byScoreDesc != 0) return byScoreDesc;
        }
        final ap = a.publishedAt?.millisecondsSinceEpoch ?? 0;
        final bp = b.publishedAt?.millisecondsSinceEpoch ?? 0;
        return bp.compareTo(ap);
      });

      if (list.length > limit) {
        return list.sublist(0, limit);
      }
      return list;
    });
  }

  Stream<List<AdModel>> getMyAds(String uid, {String? status}) {
    final aliases = _ownerAliases(uid);
    if (aliases.isEmpty) return Stream.value(const []);

    Query<Map<String, dynamic>> q = _cheapQuery()
        .where('ownerId', whereIn: aliases);
    if (status != null && status.isNotEmpty) {
      q = q.where('status', isEqualTo: status);
    }
    return q.snapshots().map((snap) {
      final list = snap.docs.map(AdModel.fromFirestore).toList();
      list.sort((a, b) {
        final da = b.updatedAt ?? b.createdAt ?? b.publishedAt;
        final db = a.updatedAt ?? a.createdAt ?? a.publishedAt;
        if (da == null && db == null) return 0;
        if (da == null) return 1;
        if (db == null) return -1;
        return da.compareTo(db);
      });
      return list;
    });
  }

  /// Сотувчининг БОШҚАЛАРГА кўринадиган (фаол) эълонлари — «Сотувчининг барча
  /// маҳсулотлари» экрани учун (OLX каби, эга 2026-11-01).
  ///
  /// Сўров шакли [getMyAds] билан бир хил (`type` + `ownerId` whereIn +
  /// `status == active`): янги индекс керак эмас; `firestore.rules` `ads`
  /// list шохи `status == 'active'` ни сўров фильтридан исботлайди.
  /// Тартиб — клиентда, янгилари олдин.
  /// Сотувчининг ФАОЛ эълонлари сони — [watchSellerActiveAds] билан айнан бир хил филтр (индекс ўша),
  /// битта `count()` агрегат («Сотувчининг бошқа маҳсулотлари» қатори, эга 2026-11-16).
  Future<int> countSellerActiveAds(String ownerId) async {
    final aliases = _ownerAliases(ownerId);
    if (aliases.isEmpty) return 0;
    final agg = await _cheapQuery()
        .where('ownerId', whereIn: aliases)
        .where('status', isEqualTo: 'active')
        .count()
        .get();
    return agg.count ?? 0;
  }

  Stream<List<AdModel>> watchSellerActiveAds(String ownerId, {int limit = feedLimit}) {
    final aliases = _ownerAliases(ownerId);
    if (aliases.isEmpty) return Stream.value(const []);
    return _cheapQuery()
        .where('ownerId', whereIn: aliases)
        .where('status', isEqualTo: 'active')
        .limit(limit)
        .snapshots()
        .map((snap) {
      final list = snap.docs.map(AdModel.fromFirestore).toList();
      list.sort((a, b) {
        final da = b.publishedAt ?? b.createdAt;
        final db = a.publishedAt ?? a.createdAt;
        if (da == null && db == null) return 0;
        if (da == null) return 1;
        if (db == null) return -1;
        return da.compareTo(db);
      });
      return list;
    });
  }

  /// Эгада ЭНГ КАМИДА битта эълон борми (ҳар қандай ҳолатда: фаол, текширувда,
  /// яширин). «＋» менюсида «Менинг дўконим» қатори шу билан танланади.
  /// Сўров шакли [getMyAds] билан бир хил (`type` + `ownerId` whereIn), фақат
  /// `limit(1)` — битта ўқиш, янги индекс керак эмас.
  Future<bool> hasAnyAd(String uid) async {
    final aliases = _ownerAliases(uid);
    if (aliases.isEmpty) return false;
    final snap = await _cheapQuery()
        .where('ownerId', whereIn: aliases)
        .limit(1)
        .get();
    return snap.docs.isNotEmpty;
  }

  Future<bool> canCreateAd(String uid) async {
    final aliases = _ownerAliases(uid);
    if (aliases.isEmpty) return false;
    var active = 0;
    for (final id in aliases) {
      final agg = await _cheapQuery()
          .where('ownerId', isEqualTo: id)
          .where('status', isEqualTo: 'active')
          .count()
          .get();
      active += agg.count ?? 0;
      if (active >= maxActivePerUser) return false;
    }
    return true;
  }

  /// Returns similar active cheap-product ads for details page.
  Future<List<AdModel>> getSimilarAds({
    required AdModel current,
    int limit = 6,
    double minScore = 0.35,
  }) async {
    if (current.id.isEmpty || limit <= 0) return const [];

    final poolSnap = await _cheapQuery()
        .where('status', isEqualTo: 'active')
        .orderBy('publishedAt', descending: true)
        .limit(40)
        .get();

    final all = poolSnap.docs.map(AdModel.fromFirestore).toList();
    final candidates = all.where((a) => a.id != current.id).toList();
    if (candidates.isEmpty) return const [];

    final currentWords = current.titleLower
        .split(RegExp(r'\s+'))
        .where((w) => w.trim().length >= 3)
        .take(6)
        .toSet();

    double clamp01(double v) {
      if (v < 0) return 0;
      if (v > 1) return 1;
      return v;
    }

    double keywordScore(AdModel ad) {
      if (currentWords.isEmpty) return 0;
      final words = ad.titleLower
          .split(RegExp(r'\s+'))
          .where((w) => w.trim().length >= 3)
          .toSet();
      final overlap = words.intersection(currentWords).length;
      return clamp01(overlap / currentWords.length);
    }

    double priceScore(AdModel ad) {
      if (current.price <= 0 || ad.price <= 0) return 0;
      final ratio = (ad.price - current.price).abs() / current.price;
      return clamp01(1 - ratio);
    }

    double freshnessScore(AdModel ad) {
      final now = DateTime.now();
      final published = ad.publishedAt ?? ad.createdAt ?? now;
      final ageDays = now.difference(published).inDays;
      return clamp01(1 - (ageDays / 30.0));
    }

    double finalScore(AdModel ad) {
      return (keywordScore(ad) * 0.50) +
          (priceScore(ad) * 0.30) +
          (freshnessScore(ad) * 0.20);
    }

    final scored = candidates
        .map((ad) => (ad: ad, score: finalScore(ad)))
        .where((item) => item.score >= minScore)
        .toList();

    scored.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      final ap = a.ad.publishedAt?.millisecondsSinceEpoch ?? 0;
      final bp = b.ad.publishedAt?.millisecondsSinceEpoch ?? 0;
      return bp.compareTo(ap);
    });

    final filtered = scored.map((item) => item.ad).toList();
    if (filtered.length > limit) {
      return filtered.sublist(0, limit);
    }
    return filtered;
  }

  /// Admin web — barcha Onlayn BOZOR e'lonlari (limit 500).
  Stream<List<AdModel>> watchAllForAdmin() {
    return _cheapQuery().limit(500).snapshots().map((snap) {
      final list = snap.docs.map(AdModel.fromFirestore).toList();
      list.sort((a, b) {
        final ap = a.publishedAt ?? a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bp = b.publishedAt ?? b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bp.compareTo(ap);
      });
      return list;
    });
  }
}
