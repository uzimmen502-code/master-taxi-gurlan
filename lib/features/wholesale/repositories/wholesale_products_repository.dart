import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../../../core/geo/geo_context.dart';
import '../../../core/geo/geo_query.dart';
import '../../../core/geo/module_geo_policy.dart';
import '../../../core/utils/catalog_search.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/idempotent_create.dart';
import '../models/wholesale_product.dart';

/// `wholesale_products/{id}` — Cloud Function йўқ, Firestore Rules орқали:
/// эга фақат `pending` ҳолатда яратади/қайтаради, admin эса
/// `status`/`adminNote`/`moderatedAt`/`moderatedBy`/`publishedAt`ни
/// ўзгартиради (`firestore.rules`даги `wholesaleProductAdminPatchOnly()`).
/// Яратишда сотувчи `wholesale_sellers`да `approved` бўлиши шарт (Rules
/// `get()` орқали текширади).
class WholesaleProductsRepository {
  WholesaleProductsRepository({FirebaseFirestore? firestore})
      : _db = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  static const feedLimit = 200;

  CollectionReference<Map<String, dynamic>> get _col =>
      _db.collection('wholesale_products');

  DocumentReference<Map<String, dynamic>> get _appSettings =>
      _db.collection('settings').doc('app');

  /// `settings/app.wholesaleProductAutoApprove` — admin ёққан/ўчирган
  /// ҚЎЛДА/АВТО тасдиқ ҳолати.
  Future<bool> isAutoApproveOn() async {
    try {
      final snap = await _appSettings.get();
      return snap.data()?['wholesaleProductAutoApprove'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Қайта уринишда такрорий маҳсулот яратилмасин (тезлик аудити 2026-12-15, C).
  final IdempotentCreator _creator = IdempotentCreator();

  /// [WholesaleProduct.id] бўш — аввалгидек `add`. Берилса (форма очилганда ясалган, [newFirestoreAutoId]) — шу
  /// ID билан `set` + таймаут; қайта уринишда ҳужжат серверда бор ва ўзиники бўлса иккинчи ёзув юборилмайди
  /// (rules: эга янгилашининг `hasOnly` рўйхатида `createdAt`/`views`/`market` йўқ — тўлиқ `set` рад этиларди).
  /// Rules ЙЎҚ ҳужжатни ўқишни ҳам рад этади (`resource.data.status` `null` устида) — шунинг учун рад = «йўқ».
  Future<String> create(WholesaleProduct product) async {
    final autoApproved = await isAutoApproveOn();
    final data = product.toFirestoreCreate(autoApproved: autoApproved);
    if (product.id.isEmpty) {
      final ref = await _col.add(data);
      return ref.id;
    }
    final ref = _col.doc(product.id);
    await _creator.create(
      id: product.id,
      write: () => ref.set(data),
      check: () => checkOwnDoc(
        ref,
        isMine: (d) => '${d['sellerId'] ?? ''}' == product.sellerId,
        deniedMeansMissing: true,
      ),
    );
    return product.id;
  }

  Future<WholesaleProduct?> fetchById(String productId) async {
    if (productId.isEmpty) return null;
    final snap = await _col.doc(productId).get();
    if (!snap.exists) return null;
    return WholesaleProduct.fromFirestore(snap);
  }

  Future<void> ownerUpdate(String productId, WholesaleProduct product, {bool keepActive = false}) async {
    if (productId.isEmpty) return;
    await _col.doc(productId).update(product.toFirestoreOwnerUpdate(keepActive: keepActive));
  }

  Future<void> deactivate(String productId) async {
    if (productId.isEmpty) return;
    await _col.doc(productId).update({
      'status': WholesaleProduct.statusInactive,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Яширилган (`inactive`) маҳсулотни қайта текширувга юбориш. Эга ўзини
  /// `active` қила олмайди (Rules): `inactive → pending`, admin тасдиқлагач
  /// яна лентада чиқади.
  Future<void> republish(String productId) async {
    if (productId.isEmpty) return;
    await _col.doc(productId).update({
      'status': WholesaleProduct.statusPending,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> delete(String productId) async {
    if (productId.isEmpty) return;
    await _col.doc(productId).delete();
  }

  /// Кўришлар +1 — `wholesale_product_stats/{id}.views`да (K2, эга 2026-12-07): маҳсулот
  /// ҳужжатидаги `views++` ҳар очилишда 2 серверий триггерни уйғотарди. Эски иловалар (≤140)
  /// маҳсулотдаги `views`га ёзишда давом этади — жами кўриш = иккаласининг йиғиндиси (ҳозир уни
  /// ўқийдиган экран йўқ). Best-effort: хато ташланмайди (чақирувчи кутмайди).
  Future<void> incrementViews(String productId) async {
    if (productId.isEmpty) return;
    try {
      await _db
          .collection('wholesale_product_stats')
          .doc(productId)
          .set({'views': FieldValue.increment(1)}, SetOptions(merge: true));
    } catch (e) {
      debugPrint('[WholesaleProducts] views $productId: $e');
    }
  }

  /// Видеообзор/пуллик реклама клипини маҳсулотга боғлаш —
  /// `TvShopRepository.addClipToItem` андозаси.
  Future<void> addVideoClip(String productId, String clipId) async {
    if (productId.isEmpty || clipId.isEmpty) return;
    await _col.doc(productId).update({
      'videoClipIds': FieldValue.arrayUnion([clipId]),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> removeVideoClip(String productId, String clipId) async {
    if (productId.isEmpty || clipId.isEmpty) return;
    await _col.doc(productId).update({
      'videoClipIds': FieldValue.arrayRemove([clipId]),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Умумий бозор — фаол маҳсулотлар.
  ///
  /// [market] берилса фақат ўша бозор (`wholesale` ёки `china`).
  /// Эски ёзувларда `market` майдони йўқ — улар улгуржи бозорга
  /// тегишли, шунинг учун улгуржи сўровида клиентда қўшилади
  /// (Firestore'да «майдон йўқ» бўйича сўров қилиб бўлмайди).
  ///
  /// [overFetch] — улгуржи сўровида (ҳудудсиз) [limit] нечага кўпайтириб ўқилади: Хитой маҳсулотлари клиентда
  /// чиқариб ташлангандан кейин ҳам [limit] та қолсин. Аралаш 1 беради (тезлик аудити 12-14, P0-7: 320 → 80
  /// ўқиш; Хитой у ерда алоҳида сўров билан келади).
  Stream<List<WholesaleProduct>> getActiveProducts({
    int limit = feedLimit,
    String? market,
    GeoScope? geo,
    int overFetch = 4,
  }) {
    // Улгуржи ҳудуд фильтри (D-GEO-10): вилоят/туман танланса — товар
    // ҳудуди (сотувчи манзилидан, сервер ёзади — `wholesale_geo.js`)
    // бўйича сервер сўрови. Ҳудудсиз товарлар (манзилсиз эски сотувчи)
    // фақат «Бутун Ўзбекистон»да. Индекс: (status, districtId, publishedAt↓).
    if (geo != null && geo.level != GeoLevel.nation) {
      return geoScopedStream<WholesaleProduct>(
        scope: geo,
        nation: () => getActiveProducts(limit: limit, market: market),
        // «Барча ҳудудларда» сотувчилар (AVA, эга 2026-11-03) — ҳар қандай
        // вилоят/туман танланганда ҳам рўйхатда.
        legacy: () => watchAllAreasProducts(market: market),
        byDistricts: (ids) => _col
            .where('status', isEqualTo: WholesaleProduct.statusActive)
            .where('districtId', whereIn: ids)
            .orderBy('publishedAt', descending: true)
            .limit(limit * 4)
            .snapshots()
            .map((s) {
          final all = s.docs.map(WholesaleProduct.fromFirestore);
          return market == null ? all.toList() : filterByMarket(all, market);
        }),
        idOf: (p) => p.id,
        compare: (a, b) => (b.publishedAt?.millisecondsSinceEpoch ?? 0)
            .compareTo(a.publishedAt?.millisecondsSinceEpoch ?? 0),
        limit: limit,
      );
    }
    final base = _col
        .where('status', isEqualTo: WholesaleProduct.statusActive)
        .orderBy('publishedAt', descending: true);

    if (market == null) {
      return base
          .limit(limit)
          .snapshots()
          .map((s) => s.docs.map(WholesaleProduct.fromFirestore).toList());
    }

    if (market == WholesaleProduct.marketChina) {
      return base
          .where('market', isEqualTo: WholesaleProduct.marketChina)
          .limit(limit)
          .snapshots()
          .map((s) => s.docs.map(WholesaleProduct.fromFirestore).toList());
    }

    // Улгуржи: `market == 'wholesale'` ва майдони умуман йўқ эскилар.
    // Иккови ҳам керак, шунинг учун филтр клиентда.
    return base
        .limit(limit * (overFetch < 1 ? 1 : overFetch))
        .snapshots()
        .map((s) => filterByMarket(
              s.docs.map(WholesaleProduct.fromFirestore),
              market,
            ).take(limit).toList());
  }

  /// [market] бозорига тегишли маҳсулотлар, тартиб сақланади —
  /// [WholesaleProduct.belongsToMarket] қоидаси бўйича.
  static List<WholesaleProduct> filterByMarket(
    Iterable<WholesaleProduct> all,
    String market,
  ) =>
      all.where((p) => p.belongsToMarket(market)).toList();

  /// Фаол маҳсулотлар — қидирув (кирилл↔лотин, `CatalogSearch`).
  ///
  /// [market] берилса қидирув фақат ўша бозор ичида кечади — Хитой
  /// бозоридан улгуржи маҳсулот чиқиб қолмаслиги учун.
  Stream<List<WholesaleProduct>> searchActiveProducts(
    String query, {
    int limit = 100,
    String? market,
    GeoScope? geo,
  }) {
    final q = query.trim();
    final poolLimit = q.isEmpty ? limit : feedLimit;
    return getActiveProducts(limit: poolLimit, market: market, geo: geo)
        .map((items) => filterBySearch(items, q, limit: limit));
  }

  /// Қидирув филтри (кирилл↔лотин) — Firestore сўровисиз. Экран лентани БИР
  /// марта олади ва ҳар ҳарфда шу функция билан филтрлайди: аввал ҳар ҳарф
  /// янги Firestore сўрови очарди.
  static List<WholesaleProduct> filterBySearch(
    List<WholesaleProduct> items,
    String query, {
    int limit = 100,
  }) {
    final q = query.trim();
    if (q.isEmpty) return items;
    final filtered = items.where((p) {
      return CatalogSearch.matches(q, [
        p.title,
        p.description,
        p.sellerCompanyName,
        '${p.basePrice}',
        ...p.searchTokens,
      ]);
    }).toList();
    if (filtered.length > limit) return filtered.sublist(0, limit);
    return filtered;
  }

  /// Сотувчининг ўз маҳсулотлари (ҳар қандай статус).
  ///
  /// [market] берилса фақат ўша бозордагилари — сотувчи «Хитой бозори»
  /// табида улгуржи маҳсулотларини кўрмасин. Филтр клиентда: сотувчида
  /// маҳсулот кам, устига эски ёзувларда `market` майдони йўқ.
  Stream<List<WholesaleProduct>> watchBySeller(
    String sellerPhone, {
    String? market,
  }) {
    final id = canonicalPhoneId(sellerPhone);
    if (id.isEmpty) return Stream.value(const []);
    return _col.where('sellerId', isEqualTo: id).snapshots().map((snap) {
      final all = snap.docs.map(WholesaleProduct.fromFirestore);
      final list =
          market == null ? all.toList() : filterByMarket(all, market);
      list.sort((a, b) {
        final at = a.updatedAt ?? a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bt = b.updatedAt ?? b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bt.compareTo(at);
      });
      return list;
    });
  }

  /// Сотувчининг ОММАВИЙ (фаол) маҳсулотлари — харидор кўради.
  ///
  /// [watchBySeller] дан фарқи: `status == active` сўровда қайд қилинади.
  /// `wholesale_products` қоидаси фақат фаол ёки ўз ҳужжатини ўқишга
  /// рухсат беради, шунинг учун бегона сотувчининг рўйхат сўрови шу
  /// шартсиз рад этилади. Тартиб клиентда (янгиси биринчи): `orderBy`
  /// қўшилса таркибий индекс керак бўлади.
  /// Сотувчининг ФАОЛ маҳсулотлари сони — [watchActiveBySeller] филтри (индекс ўша), битта `count()`
  /// («Сотувчининг бошқа маҳсулотлари» қатори, эга 2026-11-16). Бозор (Улгуржи/Хитой) бўйича ажратилмайди.
  Future<int> countActiveBySeller(String sellerId) async {
    final id = canonicalPhoneId(sellerId);
    if (id.isEmpty) return 0;
    final agg = await _col
        .where('sellerId', isEqualTo: id)
        .where('status', isEqualTo: WholesaleProduct.statusActive)
        .count()
        .get();
    return agg.count ?? 0;
  }

  Stream<List<WholesaleProduct>> watchActiveBySeller(
    String sellerId, {
    String? market,
  }) {
    final id = canonicalPhoneId(sellerId);
    if (id.isEmpty) return Stream.value(const []);
    return _col
        .where('sellerId', isEqualTo: id)
        .where('status', isEqualTo: WholesaleProduct.statusActive)
        .snapshots()
        .map((snap) => sortActiveSellerProducts(
              snap.docs.map(WholesaleProduct.fromFirestore),
              market: market,
            ));
  }

  /// «Барча ҳудудларда» кўринадиган сотувчилар (эга, 2026-11-03: AVA
  /// маҳсулотлари ҳамма ҳудудда). Белги — `wholesale_sellers.allAreas == true`;
  /// уни ФАҚАТ админ SDK ёзади (сотувчи create/update қоидаларидаги
  /// `hasOnly` рўйхатида йўқ — мижоз ўзига қўя олмайди). Сотувчи рўйхати бир
  /// марта ўқилади (кам ўзгаради), маҳсулотлар — тинглагич; 30 тадан бўлак
  /// (`whereIn` чеклови) — ҳозир 1 та сотувчи.
  Stream<List<WholesaleProduct>> watchAllAreasProducts({String? market}) {
    return Stream.fromFuture(
      _db
          .collection('wholesale_sellers')
          .where('allAreas', isEqualTo: true)
          .limit(30)
          .get()
          .then((s) => s.docs.map((d) => d.id).toList())
          .catchError((Object e) {
        // Ўқилмаса — оддий ҳудуд рўйхати ишлайверсин.
        return <String>[];
      }),
    ).asyncExpand((ids) {
      if (ids.isEmpty) return Stream.value(const <WholesaleProduct>[]);
      return _col
          .where('sellerId', whereIn: ids)
          .where('status', isEqualTo: WholesaleProduct.statusActive)
          .snapshots()
          .map((snap) => sortActiveSellerProducts(
                snap.docs.map(WholesaleProduct.fromFirestore),
                market: market,
              ));
    });
  }

  /// [watchActiveBySeller] тартиби: бозор филтри + `publishedAt` камаювчи.
  static List<WholesaleProduct> sortActiveSellerProducts(
    Iterable<WholesaleProduct> all, {
    String? market,
  }) {
    final list = market == null ? all.toList() : filterByMarket(all, market);
    int ms(WholesaleProduct p) =>
        (p.publishedAt ?? p.updatedAt ?? p.createdAt)?.millisecondsSinceEpoch ??
        0;
    list.sort((a, b) => ms(b).compareTo(ms(a)));
    return list;
  }

  /// Admin рўйхати — барча маҳсулотлар, энг янгиси биринчи. Саҳифалар
  /// (500 та + «Яна юклаш») — экранда, `AdminPagedList` орқали.
  ///
  /// Бозор филтри ([WholesaleProduct.belongsToMarket], 2026-10-07) —
  /// клиентда: эски ёзувларда `market` майдони йўқ, Firestore'да «майдон
  /// йўқ» бўйича сўраб бўлмайди. Шунинг учун саҳифалар бутун коллекция
  /// бўйича.
  ///
  /// Энг янгиси биринчи СЕРВЕРДА (2026-10-08): аввал `limit` тартибсиз эди —
  /// Firestore ID тартибида биринчи 500 тасини берарди, маҳсулот кўпайса
  /// янги/кутаётганлари рўйхатга тушмай қоларди. Бир майдонли саралаш —
  /// композит индекс керак эмас. `createdAt` ни ҳар доим илова ёзади.
  Query<Map<String, dynamic>> adminListQuery() =>
      _col.orderBy('createdAt', descending: true);

  /// Admin — фаоллаштириш. [adminId] — админ тахаллуси `adm_…` (`AdminActorAlias`, эга 2026-12-15; телефон
  /// эмас); бўш бўлса `moderatedBy` ёзилмайди.
  Future<void> approve(String productId, {required String adminId}) async {
    if (productId.isEmpty) return;
    await _col.doc(productId).update({
      'status': WholesaleProduct.statusActive,
      'publishedAt': FieldValue.serverTimestamp(),
      'moderatedAt': FieldValue.serverTimestamp(),
      if (adminId.isNotEmpty) 'moderatedBy': adminId,
    });
  }

  /// Admin — рад этиш/ёпиш (изоҳ билан). [adminId] — [approve] даги каби.
  Future<void> reject(
    String productId, {
    required String adminId,
    String note = '',
  }) async {
    if (productId.isEmpty) return;
    await _col.doc(productId).update({
      'status': WholesaleProduct.statusInactive,
      'adminNote': note,
      'moderatedAt': FieldValue.serverTimestamp(),
      if (adminId.isNotEmpty) 'moderatedBy': adminId,
    });
  }
}
