import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/platform_product.dart';

/// AVA маҳсулотлари Улгуржида (бозор экрани ва бош саҳифа Улгуржи бўлими) кўрсатиладими.
///
/// `false` (эга, 2026-11-01): AVA маҳсулотлари эганинг ЎЗ Улгуржи бўлимига кўчирилди
/// (`wholesale_products/pp_*`, сотувчи «AVA», `functions/tools/migrate_platform_to_owner_wholesale.js`) —
/// Улгуржида улар сотувчи маҳсулоти сифатида кўринади, AVA нусхаси такрорланмасин. Аралаш бозорда AVA
/// нусхаси (сават билан) ҚОЛАДИ. Қайтариш — `true`.
const bool kPlatformInWholesale = false;

/// `platform_products` — AVA товарлари каталоги (2026-10-06 дан Улгуржи
/// бозорнинг бир қисми; алоҳида «AVA дўкони» экрани йўқ).
class PlatformProductsRepository {
  PlatformProductsRepository({FirebaseFirestore? db})
      : _db = db ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _col =>
      _db.collection('platform_products');

  static const catalogLimit = 2000;

  List<PlatformProduct> _sorted(Iterable<PlatformProduct> raw) {
    final list = raw.toList();
    list.sort((a, b) {
      final byOrder = a.sortOrder.compareTo(b.sortOrder);
      if (byOrder != 0) return byOrder;
      final at = a.createdAt?.millisecondsSinceEpoch ?? 0;
      final bt = b.createdAt?.millisecondsSinceEpoch ?? 0;
      final byTime = at.compareTo(bt);
      if (byTime != 0) return byTime;
      return a.name.compareTo(b.name);
    });
    return list;
  }

  /// Кейинги тартиб рақами (рўйхат охирига қўшиш).
  Future<int> nextSortOrder() async {
    try {
      final snap = await _col
          .orderBy('sortOrder', descending: true)
          .limit(1)
          .get();
      if (snap.docs.isEmpty) return 1;
      final max = (snap.docs.first.data()['sortOrder'] as num?)?.toInt() ?? 0;
      return max < 0 ? 1 : max + 1;
    } catch (_) {
      // Индекс/бўш коллекция — каталогдан максимум.
      final all = await _col.limit(catalogLimit).get();
      var max = 0;
      for (final d in all.docs) {
        final v = (d.data()['sortOrder'] as num?)?.toInt() ?? 0;
        if (v > max) max = v;
      }
      return max + 1;
    }
  }

  /// Мижоз каталоги: барча маҳсулотлар (active/stock/price чекловсиз).
  Stream<List<PlatformProduct>> watchCatalog({int limit = catalogLimit}) {
    return _col.limit(limit).snapshots().map(
          (snap) => _sorted(snap.docs.map(PlatformProduct.fromFirestore)),
        );
  }

  /// Мижоз каталоги: барча маҳсулотлар (active/stock/price чекловсиз).
  Future<List<PlatformProduct>> fetchCatalog({int limit = catalogLimit}) async {
    final snap = await _col.limit(limit).get();
    return _sorted(snap.docs.map(PlatformProduct.fromFirestore));
  }

  /// Фаол товарлар (дўкон / витрина) — legacy; янги код `fetchCatalog` ишлатсин.
  Stream<List<PlatformProduct>> watchActive({int limit = catalogLimit}) {
    return _col
        .where('active', isEqualTo: true)
        .orderBy('sortOrder')
        .limit(limit)
        .snapshots()
        .map((snap) => snap.docs
            .map(PlatformProduct.fromFirestore)
            .toList(growable: false));
  }

  /// Админ: барча товарлар (жойлаштириш тартиби).
  Stream<List<PlatformProduct>> watchAll({int limit = catalogLimit}) {
    return _col.limit(limit).snapshots().map(
          (snap) => _sorted(snap.docs.map(PlatformProduct.fromFirestore)),
        );
  }

  Future<List<PlatformProduct>> fetchActive({int limit = catalogLimit}) async {
    final snap = await _col
        .where('active', isEqualTo: true)
        .orderBy('sortOrder')
        .limit(limit)
        .get();
    return snap.docs
        .map(PlatformProduct.fromFirestore)
        .toList(growable: false);
  }

  /// Уй «Тавсия этамиз» учун.
  /// АВТО (`platformFeaturedAuto`): барча фаол/бор товарлар.
  /// ҚЎЛДА: фақат `featuredOnHome == true`.
  Future<List<PlatformProduct>> fetchForHomeFeatured({int take = 2}) async {
    final settings = await _db.collection('settings').doc('app').get();
    // Default АВТО — витрина бўш қолмасин.
    final auto = settings.data()?['platformFeaturedAuto'] != false;
    final all = await fetchCatalog(limit: catalogLimit);
    // «Нофаол» товар витринада ҳам кўринмаслиги керак — `fetchForMarket`
    // билан бир хил қоида.
    final eligible = all.where((p) => p.active && p.price > 0).toList();
    final pool = auto
        ? eligible
        : eligible.where((p) => p.featuredOnHome).toList();
    pool.shuffle(Random());
    return pool.take(take).toList(growable: false);
  }

  /// Онлайн бозор (Аҳоли бозори) лентаси учун.
  ///
  /// Админ панелдаги ИККАЛА дарвоза ҳам ҳисобга олинади (2026-09-29):
  ///   • `active` — «нофаол» қилинган товар лентада кўринмаслиги керак;
  ///   • `showInMarket` — «бозор» белгиси олиб ташланган товар фақат
  ///     AVA дўконида қолади, лентага чиқмайди.
  /// Аввал фақат `price > 0` текширилар эди — шунинг учун ўчирилган ва
  /// «бозор»дан олиб ташланган товарлар ҳам лентага тушиб қолар,
  /// админнинг белгиси умуман ишламас эди (қурилмада сезилди).
  ///
  /// Бутун каталог (2000 тагача) ЭМАС (аудит 12-07): бош саҳифа бўлими каби индексли `active + sortOrder`
  /// сўрови, саҳифалаб — [limit] та мос товар тўпланмагунча ёки каталог тугамагунча (одатда 1 саҳифа).
  Future<List<PlatformProduct>> fetchForMarket({int limit = 40}) async {
    if (limit <= 0) return const [];
    final out = <PlatformProduct>[];
    DocumentSnapshot<Map<String, dynamic>>? cursor;
    var scanned = 0;
    while (out.length < limit && scanned < catalogLimit) {
      var q = _col.where('active', isEqualTo: true).orderBy('sortOrder').limit(limit);
      if (cursor != null) q = q.startAfterDocument(cursor);
      final snap = await q.get();
      scanned += snap.docs.length;
      out.addAll(marketEligible(snap.docs.map(PlatformProduct.fromFirestore)));
      if (snap.docs.length < limit) break;
      cursor = snap.docs.last;
    }
    return out.take(limit).toList(growable: false);
  }

  /// «Менинг машинам»: рағбат туркуми белгиланган товарлар (бутун каталог эмас, аудит 12-07). `!= ''` — бир майдонли
  /// автоматик индекс (янги композит индекс керак эмас); фаол/нарх филтри — клиентда ([autoHubProducts]).
  Future<List<PlatformProduct>> fetchWithIncentiveCategory({int limit = catalogLimit}) async {
    final snap = await _col.where('incentiveCategory', isNotEqualTo: '').limit(limit).get();
    return _sorted(snap.docs.map(PlatformProduct.fromFirestore));
  }

  /// Аралаш бозорга чиқадиган AVA товари (экран ва бош саҳифа бўлими учун
  /// ЯГОНА қоида): фаол, «бозор» белгиси бор, нархи бор.
  static List<PlatformProduct> marketEligible(Iterable<PlatformProduct> all) =>
      all.where((p) => p.active && p.showInMarket && p.price > 0).toList(growable: false);

  /// Улгуржи бозор лентаси учун — AVA дўкони товарлари.
  ///
  /// Улгуржида AVA (`platform_products`) лентаси ЎЧИҚ — [kPlatformInWholesale].
  ///
  /// Эга қарори (2026-10-06): «AVA дўкони тўлиқ Улгуржига ўтади. Ҳамма
  /// фаол AVA товари Улгуржи лентасида». Аввал (2026-09-29) фақат нарх
  /// поғонаси қўйилган товар чиқарди — продакшнда поғонали товар 0 та
  /// эди, яъни лентада AVA товари умуман кўринмасди.
  Future<List<PlatformProduct>> fetchForWholesale({
    int limit = catalogLimit,
  }) async {
    final all = await fetchCatalog(limit: catalogLimit);
    return wholesaleEligible(all).take(limit).toList(growable: false);
  }

  /// Бош саҳифадаги «Улгуржи бозор» бўлими учун AVA товарлари (эга
  /// қарори 2026-10-07: «бош саҳифада ҳам чиқсин, AVA дўкони энди
  /// Улгуржи бозор»).
  ///
  /// Бутун каталог ЭМАС: бош саҳифа ҳар очилишда 2000 тагача ҳужжат
  /// ўқимаслиги учун индексли `active + sortOrder` сўрови ва [limit]
  /// (37-қоида). Тўлиқ рўйхат — «Ҳаммаси» (Улгуржи экрани) орқали.
  Future<List<PlatformProduct>> fetchForWholesaleShelf({int limit = 20}) async {
    final active = await fetchActive(limit: limit);
    return wholesaleEligible(active);
  }

  /// Улгуржи лентасига чиқадиган AVA товарлари: ФАОЛ ва сотиладиган
  /// (нархи ёки поғонаси бор — «0 сўм» карточка чиқмасин). Поғона шарт
  /// ЭМАС. Тартиб сақланади.
  static List<PlatformProduct> wholesaleEligible(
    Iterable<PlatformProduct> all,
  ) =>
      all
          .where((p) => p.active && p.price > 0)
          .toList(growable: false);

  /// Рағбат туркумлари бўйича (масалан, Мошина бозори «Эҳтиёт қисмлар»: шина/мой/аккумулятор) — бутун каталог
  /// ЭМАС (аудит M11, 2026-12-07: аввал 2000 тагача ҳужжат ўқиларди). Битта майдон `in` сўрови — автоматик индекс.
  /// Туркум ёзуви нормалланган ([PlatformProduct.normalizeIncentiveCategory], админ шу кўринишда ёзади).
  Future<List<PlatformProduct>> fetchByIncentiveCategories(List<String> categories, {int limit = 200}) async {
    final cats = {for (final c in categories) PlatformProduct.normalizeIncentiveCategory(c)}..remove('');
    if (cats.isEmpty) return const [];
    final snap = await _col.where('incentiveCategory', whereIn: cats.take(30).toList()).limit(limit).get();
    return _sorted(snap.docs.map(PlatformProduct.fromFirestore));
  }

  Future<PlatformProduct?> getById(String id) async {
    final doc = await _col.doc(id).get();
    if (!doc.exists) return null;
    return PlatformProduct.fromFirestore(doc);
  }

  /// Янги маҳсулот — ҳамиша рўйхат охирига (`sortOrder` = next).
  Future<String> create(PlatformProduct product) async {
    final order = await nextSortOrder();
    return createAppended(product, sortOrder: order);
  }

  /// Берилган `sortOrder` билан яратиш (кўп қўшиш учун кетма-кет).
  Future<String> createAppended(
    PlatformProduct product, {
    required int sortOrder,
  }) async {
    final ref = product.id.isEmpty ? _col.doc() : _col.doc(product.id);
    await ref.set(product.copyWith(sortOrder: sortOrder).toFirestoreCreate());
    return ref.id;
  }

  Future<void> update(PlatformProduct product) async {
    await _col.doc(product.id).update(product.toFirestoreUpdate());
  }

  Future<void> delete(String id) async {
    await _col.doc(id).delete();
  }

  Future<void> setActive(String id, bool active) async {
    await _col.doc(id).update({
      'active': active,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Танланганларга `food` | `non_food` қўйиш (batch).
  Future<void> setGoodsKindBatch(Iterable<String> ids, String kind) async {
    final k = PlatformProduct.normalizeKind(kind);
    if (k.isEmpty) {
      throw ArgumentError('goodsKind food|non_food бўлиши керак');
    }
    final list = ids.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (list.isEmpty) return;
    const chunk = 400;
    for (var i = 0; i < list.length; i += chunk) {
      final batch = _db.batch();
      final end = (i + chunk < list.length) ? i + chunk : list.length;
      for (var j = i; j < end; j++) {
        batch.update(_col.doc(list[j]), {
          'goodsKind': k,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
    }
  }

  /// Танланганлар → `non_food`, қолган каталог → `food`.
  Future<void> setNonFoodSelectedRestFood({
    required Iterable<String> nonFoodIds,
    required Iterable<String> allIds,
  }) async {
    final nonFood = nonFoodIds
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet();
    if (nonFood.isEmpty) return;
    final rest = allIds
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty && !nonFood.contains(e))
        .toList(growable: false);
    await setGoodsKindBatch(nonFood, PlatformProduct.kindNonFood);
    if (rest.isNotEmpty) {
      await setGoodsKindBatch(rest, PlatformProduct.kindFood);
    }
  }
}
