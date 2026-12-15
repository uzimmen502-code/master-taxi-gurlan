import '../../../core/service_config_holder.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';

import '../domain/business.dart';

/// `businesses` — мижоз томони (`functions/business_directory.js`).
///
/// Ёзув ФАҚАТ callable орқали (rules'да client-write ёпиқ); ўқиш — логин қилган фойдаланувчи.
class BusinessRepository {
  BusinessRepository({FirebaseFirestore? firestore, FirebaseFunctions? functions})
      : _firestore = firestore,
        _functions = functions;

  // Лазй: Firebase инициализациясиз (виджет тестларида) обуна яратилмайди.
  final FirebaseFirestore? _firestore;
  final FirebaseFunctions? _functions;
  FirebaseFirestore get _db => _firestore ?? FirebaseFirestore.instance;
  FirebaseFunctions get _fns => _functions ?? FirebaseFunctions.instance;

  CollectionReference<Map<String, dynamic>> get _col => _db.collection('businesses');

  /// Камера қоплаган `geohash4` катакчаларидаги объектлар (≤ 30 катак, ≤ [limit] ёзув).
  Future<List<Business>> fetchInCells(List<String> cells, {int limit = 400}) async {
    if (cells.isEmpty) return const [];
    final snap = await _col.where('geohash4', whereIn: cells).limit(limit).get();
    return _parse(snap.docs);
  }

  /// [fetchInCells] билан бир хил катаклардаги объектлар СОНИ — ҳужжатлар юкланмайди: Firestore `count()`
  /// агрегацияси (ҳар 1000 тагача мосликка 1 ўқиш), тингловчи йўқ. Блокланган ва фақат онлайн объектда
  /// `geohash4` йўқ (сервер `business_directory.js` олиб ташлайди) — улар саналмайди, харита ҳам уларни чизмайди.
  /// Офлайн ёки хато — хато ташланади (чақирувчи сонсиз кўрсатади; сохта сон йўқ).
  Future<int> countInCells(List<String> cells) async {
    if (cells.isEmpty) return 0;
    final snap = await _col.where('geohash4', whereIn: cells).count().get();
    final n = snap.count;
    if (n == null) throw StateError('BUSINESS_COUNT_MISSING');
    return n;
  }

  /// Менинг объектларим. Индекс керак эмас (битта тенглик); тартиб — мижозда.
  Stream<List<Business>> watchMine(String ownerId) {
    return _col.where('ownerId', isEqualTo: ownerId).snapshots().map((s) {
      final list = _parse(s.docs);
      list.sort((a, b) => (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)));
      return list;
    });
  }

  /// Админ рўйхати: энг янгилари (чекланган).
  Future<List<Business>> fetchRecent({int limit = 200}) async {
    final snap = await _col.orderBy('createdAt', descending: true).limit(limit).get();
    return _parse(snap.docs);
  }

  /// Админ: битта эганинг барча объектлари (бир марта ўқиш; [watchMine] сўрови билан бир хил).
  Future<List<Business>> fetchByOwner(String ownerId) async {
    if (ownerId.isEmpty) return const [];
    final snap = await _col.where('ownerId', isEqualTo: ownerId).get();
    return _parse(snap.docs);
  }

  /// Битта объект (бир марта ўқиш); йўқ ёки яроқсиз — `null`. «Буюртма бериш» тугмаси учун: объект харитада
  /// (онлайн эмас), блокланмаган ва тури курьер етказишига мос эканини билиш.
  Future<Business?> fetchById(String businessId) async {
    if (businessId.isEmpty) return null;
    final d = await _col.doc(businessId).get();
    final data = d.data();
    return d.exists && data != null ? Business.tryFromMap(d.id, data) : null;
  }

  /// Объект тури (`id → category wire`) — `whereIn` бўлаклари ≤30 та (Firestore чеклови). Топилмаган/яроқсиз id
  /// натижада йўқ. Уйдаги «Яқиндаги эълонлар» (Деҳқон: дўкон эмаслигини билиш, эга 2026-11-17).
  Future<Map<String, String>> fetchCategoriesByIds(Iterable<String> ids) async {
    final list = <String>{for (final i in ids) if (i.trim().isNotEmpty) i.trim()}.toList();
    final out = <String, String>{};
    for (var i = 0; i < list.length; i += 30) {
      final end = i + 30 < list.length ? i + 30 : list.length;
      final snap = await _col.where(FieldPath.documentId, whereIn: list.sublist(i, end)).get();
      for (final b in _parse(snap.docs)) {
        out[b.id] = b.category.wire;
      }
    }
    return out;
  }

  List<Business> _parse(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) {
    final out = <Business>[];
    for (final d in docs) {
      final b = Business.tryFromMap(d.id, d.data());
      if (b != null) out.add(b);
    }
    return out;
  }

  /// Яратиш (ID'сиз) ёки таҳрир ([businessId] билан). Яратишда [clientRequestId] шарт: икки марта
  /// босилса ҳам битта ёзув (21-банд).
  Future<String> upsertMine(
    Business b, {
    String? businessId,
    required String clientRequestId,
  }) async {
    final res = await _fns.httpsCallable('upsertMyBusiness').call<Object?>({
      ...b.toCallable(),
      if (businessId != null && businessId.isNotEmpty) 'businessId': businessId,
      'clientRequestId': clientRequestId,
      // Сервер модул дарвозаси тепада танланган туман бўйича (эга, 2026-10-31).
      ...ServiceConfigHolder.moduleGeoField,
    });
    final d = res.data as Map;
    return '${d['businessId']}';
  }

  Future<void> deleteMine(String businessId) async {
    await _fns.httpsCallable('deleteMyBusiness').call<Object?>({'businessId': businessId});
  }

  /// Овқатланиш объектини эганинг ресторан бўлимига (меню, буюртма, курьер) улайди (`linkBusinessRestaurant`,
  /// эга 2026-11-03). Сервер текширади: иккаласи ҳам чақирувчиники, объект `food`, онлайн эмас, блокланмаган,
  /// ресторан бошқа объектга уланмаган. Идемпотент (ўша жуфт қайта — ўзгариш йўқ). Хато коди — [errorCode]:
  /// `BUSINESS_NOT_FOUND` · `BUSINESS_BLOCKED` · `BUSINESS_NOT_FOOD` · `BUSINESS_ONLINE` · `RESTAURANT_NOT_FOUND` ·
  /// `RESTAURANT_ALREADY_LINKED`.
  Future<void> linkRestaurant(String businessId, String restaurantId) async {
    await _fns.httpsCallable('linkBusinessRestaurant').call<Object?>({
      'businessId': businessId,
      'restaurantId': restaurantId,
    });
  }

  /// Асосий онлайн дўконни ўчириш (`deleteMyMainShop`): ичида дўкон бўлса — `SHOP_HAS_INNER_SHOPS`, блокланган —
  /// `SHOP_BLOCKED` ([errorCode]). Дўкон номи ва ўз маҳсулотлари ўчади; улгуржи/Аҳоли эълонлари қолади.
  Future<void> deleteMainShop() async {
    await _fns.httpsCallable('deleteMyMainShop').call<Object?>(const {});
  }

  /// Админ ЯНГИ объект қўшади (эга қарори 2026-10-23). [ownerPhone] берилса — ёзув шу фойдаланувчиники;
  /// берилмаса — эгасиз (фақат админ таҳрирлайди). [clientRequestId] такрор босишда битта ёзув беради.
  Future<String> adminCreate(
    Business b, {
    required String reason,
    required String clientRequestId,
    String ownerPhone = '',
  }) async {
    final res = await _fns.httpsCallable('adminCreateBusiness').call<Object?>({
      ...b.toCallable(),
      if (ownerPhone.trim().isNotEmpty) 'ownerPhone': ownerPhone.trim(),
      'reason': reason,
      'clientRequestId': clientRequestId,
    });
    return '${(res.data as Map)['businessId']}';
  }

  Future<void> adminUpdate(Business b, {required String reason}) async {
    await _fns.httpsCallable('adminUpdateBusiness').call<Object?>({
      ...b.toCallable(),
      'businessId': b.id,
      'reason': reason,
    });
  }

  Future<void> adminDelete(String businessId, {required String reason}) async {
    await _fns.httpsCallable('adminDeleteBusiness').call<Object?>({
      'businessId': businessId,
      'reason': reason,
    });
  }

  /// Админ объект маҳсулотини таҳрирлайди (сервер: `adminUpdateBusinessProduct`, audit + сабаб шарт, 41-банд).
  /// Фақат берилган майдонлар юборилади; [status] — `active` | `blocked`.
  Future<void> adminUpdateProduct(
    String itemId, {
    required String reason,
    String? title,
    int? price,
    String? description,
    String? kind,
    String? status,
  }) async {
    await _fns.httpsCallable('adminUpdateBusinessProduct').call<Object?>({
      'itemId': itemId,
      'reason': reason,
      if (title != null) 'title': title,
      if (price != null) 'price': price,
      if (description != null) 'description': description,
      if (kind != null) 'kind': kind,
      if (status != null) 'status': status,
    });
  }

  /// Йўналиш дўконини блоклаш/очиш (`adminSetBusinessStatus`): харитадан йўқолади, маҳсулотлари блокланади.
  /// [status] — `active` | `blocked`. Блокланган маҳсулотлар сони қайтарилади.
  Future<int> adminSetStatus(String businessId, {required String status, required String reason}) async {
    final res = await _fns.httpsCallable('adminSetBusinessStatus').call<Object?>({
      'businessId': businessId,
      'status': status,
      'reason': reason,
    });
    final n = (res.data as Map?)?['products'];
    return n is int ? n : 0;
  }

  /// Бутун онлайн дўконни блоклаш/очиш (`adminSetShopStatus`): эганинг барча йўналишлари ва маҳсулотлари.
  Future<void> adminSetShopStatus(String ownerPhone, {required String status, required String reason}) async {
    await _fns.httpsCallable('adminSetShopStatus').call<Object?>({
      'ownerPhone': ownerPhone,
      'status': status,
      'reason': reason,
    });
  }

  /// Эганинг онлайн дўкони, йўналиши [businessId] ёки а'зоси бўлган кафе-ресторан [restaurantId] доимий ҳаволаси
  /// (`getMyShopLink`): бир марта берилади, ўзгармайди; телефон йўқ. Қайтаради: `https://…/s/<publicId>`.
  Future<String> getMyShopLink({String businessId = '', String restaurantId = ''}) async {
    final res = await _fns.httpsCallable('getMyShopLink').call<Object?>({
      if (businessId.isNotEmpty) 'businessId': businessId,
      if (restaurantId.isNotEmpty) 'restaurantId': restaurantId,
    });
    return '${(res.data as Map)['url']}';
  }

  /// Веб-ҳаволадаги ID → қайси онлайн дўкон ва йўналиш ёки қайси кафе-ресторан (`resolveShopLink`, логинсиз).
  /// Блокланган/тасдиқланмаган/номаълум — `null` (бошқа объект очилмайди).
  ///
  /// Махфийлик 2-қисм (эга 2026-12-15, шартнома §4.3): дўкон эгаси — `ownerUid`; жавобдаги `ownerPhone` (эски
  /// APK'лар учун, cutoff'гача) ИШЛАТИЛМАЙДИ. uid ҳам, объект ҳам йўқ (сервер ҳали янгиланмаган) — `null`.
  Future<({String ownerUid, String businessId, String restaurantId})?> resolveShopLink(String publicId) async {
    final res = await _fns.httpsCallable('resolveShopLink').call<Object?>({'publicId': publicId});
    final d = res.data as Map;
    if (d['available'] != true) return null;
    if (d['kind'] == 'restaurant') {
      final rid = '${d['restaurantId'] ?? ''}';
      return rid.isEmpty ? null : (ownerUid: '', businessId: '', restaurantId: rid);
    }
    final uid = '${d['ownerUid'] ?? ''}'.trim();
    final biz = '${d['businessId'] ?? ''}'.trim();
    if (uid.isEmpty && biz.isEmpty) return null;
    return (ownerUid: uid, businessId: biz, restaurantId: '');
  }

  /// Харидор шикояти (`submitShopComplaint`): [targetType] — `shop_item` (маҳсулот ID) ёки `shop` (сотувчи телефони).
  /// Такрор юборилса сервер янги ёзув очмайди.
  Future<void> submitComplaint({required String targetType, required String targetId, required String reason}) async {
    await _fns.httpsCallable('submitShopComplaint').call<Object?>({
      'targetType': targetType,
      'targetId': targetId,
      'reason': reason,
    });
  }

  /// Юмшоқ ўчириш (`status: deleted`), audit'да нусха сақланади.
  Future<void> adminDeleteProduct(String itemId, {required String reason}) async {
    await _fns.httpsCallable('adminDeleteBusinessProduct').call<Object?>({
      'itemId': itemId,
      'reason': reason,
    });
  }

  /// Callable хатосидан диагностика коди (`details.code`) — UI оддий жумла кўрсатади (25-банд).
  static String errorCode(Object e) {
    if (e is FirebaseFunctionsException) {
      final d = e.details;
      if (d is Map && d['code'] != null) return '${d['code']}';
    }
    debugPrint('[BusinessRepository] $e');
    return '';
  }

  /// `deleteMyBusiness` хатоси → матн калити (эга 2026-12-03): блок; уланган ресторанда тугалланмаган
  /// буюртма/брон бўлса объект ҲАМ ўчмайди; қолгани — умумий хабар (хом хато йўқ). «Менинг бизнесим» ва
  /// завод бошқаруви экрани учун ЯГОНА манба.
  static String deleteErrorKey(Object e) {
    switch (errorCode(e)) {
      case 'BUSINESS_BLOCKED':
        return 'bizmap_delete_blocked';
      case 'RESTAURANT_HAS_ACTIVE_ORDERS':
        return 'bizmap_delete_rest_active_orders';
      case 'RESTAURANT_HAS_ACTIVE_BOOKINGS':
        return 'bizmap_delete_rest_active_bookings';
      default:
        return 'bizmap_err_generic';
    }
  }
}
