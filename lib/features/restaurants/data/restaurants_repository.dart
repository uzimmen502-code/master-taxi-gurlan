// Кафе-ресторанлар — репозиторий.
//
// ЁЗИШ — фақат callable орқали (`functions/restaurant_orders.js`, default
// codebase, us-central1): нарх, ҳолат ўтишлари, 2 % — серверда. ЎҚИШ —
// Firestore stream (ресторанлар, меню, буюртма). Қоидалар:
// `restaurants` `status == approved` рўйхати ҳаммага; буюртма — эгасига.

import '../../../core/service_config_holder.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/utils/idempotent_create.dart';
import '../../../core/utils/merged_stream.dart';
import '../../../models/order_model.dart';
import '../../../utils/geo_hash.dart';
import '../domain/bookings.dart';
import '../domain/courier_tracking.dart';
import '../domain/cuisine.dart';
import '../domain/dish_facts.dart';
import '../domain/dish_stats.dart';
import '../domain/handover.dart';
import '../domain/qty_tiers.dart';
import '../domain/menu_category_choice.dart';
import '../domain/restaurant_models.dart';
import '../domain/restaurant_sections.dart';
import '../domain/restaurants_access.dart';
import '../domain/seasons.dart';

class RestaurantsException implements Exception {
  const RestaurantsException(this.code, this.reason, this.message, {this.details});

  /// `FirebaseFunctionsException.code` (`failed-precondition`, …).
  final String code;

  /// Сервер `details.code` — диагностика коди (`RESTAURANT_PAUSED`, …).
  final String reason;
  final String message;
  final Map<String, dynamic>? details;

  String get l10nKey => restaurantsErrorKey(reason);

  @override
  String toString() => 'RestaurantsException($code/$reason): $message';
}

/// [RestaurantsRepository.fetchSectionDishes] натижаси: [truncated] — чегарага етилди, рўйхат тўлиқ эмас.
class SectionDishesResult {
  const SectionDishesResult(this.dishes, {this.truncated = false});

  final List<SectionDish> dishes;
  final bool truncated;
}

class DeliveryQuote {
  const DeliveryQuote({
    required this.deliveryMode,
    required this.deliveryFee,
    this.distanceMeters,
    this.tariffVersion,
  });

  final String deliveryMode;
  final int deliveryFee;
  final int? distanceMeters;
  final int? tariffVersion;

  factory DeliveryQuote.fromMap(Map<String, dynamic> m) => DeliveryQuote(
        deliveryMode: (m['deliveryMode'] ?? '') as String,
        deliveryFee: (m['deliveryFee'] as num?)?.toInt() ?? 0,
        distanceMeters: (m['distanceMeters'] as num?)?.toInt(),
        tariffVersion: (m['tariffVersion'] as num?)?.toInt(),
      );
}

class PlaceOrderResult {
  const PlaceOrderResult({
    required this.orderId,
    required this.itemsTotal,
    required this.deliveryFee,
    required this.total,
    this.duplicate = false,
    this.scheduledForMs,
  });

  /// Олдиндан буюртманинг бажарилиш вақти (сервер қайтаради); оддий буюртмада `null`.
  final int? scheduledForMs;

  final String orderId;
  final int itemsTotal;
  final int deliveryFee;
  final int total;
  final bool duplicate;

  factory PlaceOrderResult.fromMap(Map<String, dynamic> m) => PlaceOrderResult(
        orderId: (m['orderId'] ?? '') as String,
        itemsTotal: (m['itemsTotal'] as num?)?.toInt() ?? 0,
        deliveryFee: (m['deliveryFee'] as num?)?.toInt() ?? 0,
        total: (m['total'] as num?)?.toInt() ?? 0,
        duplicate: m['duplicate'] == true,
        scheduledForMs: (m['scheduledForMs'] as num?)?.toInt(),
      );
}

/// Курьер учун яқиндаги буюртма проекцияси (`listNearbyRestaurantOrders`):
/// мижоз телефони, исми ва матнли манзили ЙЎҚ (40-қоида); нуқтаси — тахминий ([dropLat]).
class NearbyRestaurantOrder {
  const NearbyRestaurantOrder({
    required this.id,
    required this.restaurantId,
    required this.restaurantName,
    required this.restaurantAddress,
    required this.restaurantStatus,
    required this.deliveryFee,
    required this.deliveryPaymentMethod,
    required this.foodPaymentMethod,
    required this.buyoutAmount,
    this.restaurantLat,
    this.restaurantLng,
    this.distanceMeters,
    this.courierToRestaurantM,
    this.prepTimeMin,
    this.readyAt,
    this.createdAt,
    this.dropLat,
    this.dropLng,
  });

  /// Мижоз нуқтаси ~110 м аниқликда (эга 2026-11-29): сервер фақат тасдиқланган курьерга, жойлашув
  /// юборилганда ва радиус ичида беради; акс ҳолда `null` (аниқ нуқта — олгандан кейин).
  final double? dropLat;
  final double? dropLng;

  bool get hasDropPoint => dropLat != null && dropLng != null && restaurantLat != null && restaurantLng != null;

  final String id;
  final String restaurantId;
  final String restaurantName;
  final String restaurantAddress;
  final String restaurantStatus;
  final int deliveryFee;
  final String deliveryPaymentMethod;
  final String foodPaymentMethod;

  /// Выкуп суммаси (нақд буюртмада курьер ресторанга тўлайди); 0 — олдиндан тўланган.
  final int buyoutAmount;
  final double? restaurantLat;
  final double? restaurantLng;
  final int? distanceMeters;
  final int? courierToRestaurantM;
  final int? prepTimeMin;
  final DateTime? readyAt;
  final DateTime? createdAt;

  bool get isBuyout => foodPaymentMethod == 'cash_buyout';

  factory NearbyRestaurantOrder.fromMap(Map<String, dynamic> m) {
    DateTime? ms(dynamic v) =>
        v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
    return NearbyRestaurantOrder(
      id: (m['id'] ?? '') as String,
      restaurantId: (m['restaurantId'] ?? '') as String,
      restaurantName: (m['restaurantName'] ?? '') as String,
      restaurantAddress: (m['restaurantAddress'] ?? '') as String,
      restaurantStatus: (m['restaurantStatus'] ?? '') as String,
      deliveryFee: (m['deliveryFee'] as num?)?.toInt() ?? 0,
      deliveryPaymentMethod: (m['deliveryPaymentMethod'] ?? 'cash') as String,
      foodPaymentMethod: (m['foodPaymentMethod'] ?? '') as String,
      buyoutAmount: (m['buyoutAmount'] as num?)?.toInt() ?? 0,
      restaurantLat: (m['restaurantLat'] as num?)?.toDouble(),
      restaurantLng: (m['restaurantLng'] as num?)?.toDouble(),
      distanceMeters: (m['distanceMeters'] as num?)?.toInt(),
      courierToRestaurantM: (m['courierToRestaurantM'] as num?)?.toInt(),
      prepTimeMin: (m['prepTimeMin'] as num?)?.toInt(),
      readyAt: ms(m['readyAtMs']),
      createdAt: ms(m['createdAtMs']),
      dropLat: (m['dropLat'] as num?)?.toDouble(),
      dropLng: (m['dropLng'] as num?)?.toDouble(),
    );
  }
}

/// Курьер выкуп созламаси (`courierSetBuyoutPrefs`): ёқилган бўлса нақд
/// буюртмаларда курьер таом пулини ресторанга ўзи тўлайди, лимитгача.
class CourierBuyoutPrefs {
  const CourierBuyoutPrefs({required this.enabled, required this.limit});

  final bool enabled;
  final int limit;
}

class RestaurantsRepository {
  RestaurantsRepository({FirebaseFirestore? firestore, FirebaseFunctions? functions})
      : _db = firestore ?? FirebaseFirestore.instance,
        _fn = functions ?? FirebaseFunctions.instance;

  final FirebaseFirestore _db;
  final FirebaseFunctions _fn;

  CollectionReference<Map<String, dynamic>> get _restaurants => _db.collection('restaurants');
  CollectionReference<Map<String, dynamic>> get _orders => _db.collection('orders');

  // ── Ўқиш ───────────────────────────────────────────────────────────

  /// Тасдиқланган ресторанлар — қоида `where status == approved` талаб қилади.
  /// Масофа бўйича тартиб — чақирувчида (фойдаланувчи координатаси билан).
  Stream<List<Restaurant>> watchApproved({int limit = 50}) => _restaurants
      .where('status', isEqualTo: 'approved')
      .limit(limit)
      .snapshots()
      .map((s) => s.docs.map(Restaurant.fromDoc).toList(growable: false));

  /// [since] дан кейин яратилган тасдиқланган ресторанлар, энг янгиси олдин (уйдаги «Янги уй ошпази» карточкаси,
  /// эга 2026-11-16). Индекс: (status ASC, createdAt DESC). Индекс ҳали йўқ (`failed-precondition`) — мавжуд
  /// [watchApproved] сўрови (биринчи жавоб) + клиент филтри.
  Future<List<Restaurant>> fetchRecentApproved({required DateTime since, int limit = 10}) async {
    try {
      final snap = await _restaurants
          .where('status', isEqualTo: 'approved')
          .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(since))
          .orderBy('createdAt', descending: true)
          .limit(limit)
          .get();
      return snap.docs.map(Restaurant.fromDoc).toList(growable: false);
    } on FirebaseException catch (e) {
      if (e.code != 'failed-precondition') rethrow;
      debugPrint('[Restaurants] RESTAURANTS_RECENT_INDEX_MISSING: fallback watchApproved');
      final all = await watchApproved(limit: 50).first;
      return [
        for (final r in all)
          if (r.createdAt != null && !r.createdAt!.isBefore(since)) r,
      ];
    }
  }

  /// «Яқиндаги» радиуси (D-GEO-4, геo 4-босқич). PROPOSED: етказиб бериш
  /// тарифи стандарти 15 км (`DEFAULT_MAX_KM`) + олиб кетиш учун захира.
  static const nearbyRadiusKm = 20.0;

  /// Яқиндаги тасдиқланган ресторанлар — СЕРВЕР сўрови (D-GEO-4): мавжуд
  /// `geohash` (7 белги, `restaurantRegister` / [updateProfile] ёзади)
  /// префикси бўйича 9 та geohash-4 катак (~20×39 км), кейин аниқ масофа
  /// [radiusKm] ичида. Аввал бутун тасдиқланган рўйхат юкланиб, масофа
  /// фақат тартиб учун эди. Индекс: (status, geohash).
  Stream<List<Restaurant>> watchNearby({
    required double lat,
    required double lng,
    double radiusKm = nearbyRadiusKm,
    int perCellLimit = 50,
  }) =>
      watchNearbyCapped(
        lat: lat,
        lng: lng,
        radiusKm: radiusKm,
        centerCellLimit: perCellLimit,
        neighborCellLimit: perCellLimit,
      );

  /// [watchNearby] нинг ўқиш чегараланган шакли (бош экран бўлими, эга 2026-12-06): фойдаланувчи
  /// турган катак [centerCellLimit] та, 8 қўшни катак [neighborCellLimit] тадан — жами ўқиш
  /// ≤ center + 8 × neighbor (+ намуналар, улар фақат ҳақиқий ресторан 3 тадан кам бўлганда бор).
  /// Катак ичида тартиб — geohash (масофа эмас), шунинг учун марказ катакка кўпроқ жой.
  Stream<List<Restaurant>> watchNearbyCapped({
    required double lat,
    required double lng,
    double radiusKm = nearbyRadiusKm,
    required int centerCellLimit,
    required int neighborCellLimit,
  }) {
    final cells = GeoHash.neighborsForRadius(lat, lng, precision: 4);
    Stream<List<Restaurant>> cell(String h, int limit) => _restaurants
        .where('status', isEqualTo: 'approved')
        .orderBy('geohash')
        .startAt([h])
        .endAt(['$h~'])
        .limit(limit)
        .snapshots()
        .map((s) => s.docs.map(Restaurant.fromDoc).toList(growable: false));
    var merged = cell(cells.first, centerCellLimit);
    for (final h in cells.skip(1)) {
      merged = mergeListStreams(merged, cell(h, neighborCellLimit), idOf: (r) => r.id);
    }
    // Намуна ресторанлар (эга қарори, 2026-10-23): фойдаланувчи қайси туманда бўлса ҳам кўринсин — ҳақиқийлардан кейин.
    merged = mergeListStreams(merged, watchDemos(), idOf: (r) => r.id);
    return merged.map((all) => withinRadius(all, lat, lng, radiusKm));
  }

  /// Намуна ресторанлар (`isDemo == true`, ≤12): иккита тенглик — битта майдонли индекслар кифоя, янги индекс керак эмас.
  /// Сервер биринчи 3 та ҳақиқий субъектдан кейин ўчиради.
  Stream<List<Restaurant>> watchDemos({int limit = 20}) => _restaurants
      .where('status', isEqualTo: 'approved')
      .where('isDemo', isEqualTo: true)
      .limit(limit)
      .snapshots()
      .map((s) => s.docs.map(Restaurant.fromDoc).toList(growable: false));

  /// [radiusKm] ичидагилар, энг яқини биринчи. Координатасиз — чиқмайди. Намуналар (`isDemo`) масофадан қатъи назар, охирида.
  static List<Restaurant> withinRadius(
    Iterable<Restaurant> all,
    double lat,
    double lng,
    double radiusKm,
  ) {
    final rows = <(Restaurant, double)>[];
    final demos = <Restaurant>[];
    for (final r in all) {
      if (r.isDemo) {
        demos.add(r);
        continue;
      }
      final d = r.distanceKmFrom(lat, lng);
      if (d != null && d <= radiusKm) rows.add((r, d));
    }
    rows.sort((a, b) => a.$2.compareTo(b.$2));
    demos.sort((a, b) => a.name.compareTo(b.name));
    return [for (final x in rows) x.$1, ...demos];
  }

  Stream<Restaurant?> watchRestaurant(String id) => _restaurants
      .doc(id)
      .snapshots()
      .map((d) => d.exists ? Restaurant.fromDoc(d) : null);

  Future<Restaurant?> getRestaurant(String id) async {
    final d = await _restaurants.doc(id).get();
    return d.exists ? Restaurant.fromDoc(d) : null;
  }

  /// Эганинг ўз ресторанлари (қоида: `where ownerUid == мен`).
  Stream<List<Restaurant>> watchMine(String ownerUid) => _restaurants
      .where('ownerUid', isEqualTo: ownerUid)
      .snapshots()
      .map((s) => s.docs.map(Restaurant.fromDoc).toList(growable: false));

  Stream<List<MenuCategory>> watchCategories(String restaurantId) => _restaurants
      .doc(restaurantId)
      .collection('menu_categories')
      .snapshots()
      .map((s) => s.docs.map(MenuCategory.fromDoc).toList()
        ..sort((a, b) => a.sort.compareTo(b.sort)));

  Stream<List<MenuItem>> watchMenu(String restaurantId) => _restaurants
      .doc(restaurantId)
      .collection('menu_items')
      .snapshots()
      .map((s) => s.docs.map(MenuItem.fromDoc).toList()
        ..sort((a, b) => a.sort != b.sort ? a.sort.compareTo(b.sort) : a.name.compareTo(b.name)));

  Stream<OrderModel?> watchOrder(String orderId) => _orders
      .doc(orderId)
      .snapshots()
      .map((d) => d.exists ? OrderModel.fromDoc(d) : null);

  /// Ресторан а'зоси учун — ўз ресторанининг буюртмалари (қоида:
  /// `where restaurantId == X`).
  Stream<List<OrderModel>> watchRestaurantOrders(String restaurantId, {int limit = 100}) => _orders
      .where('restaurantId', isEqualTo: restaurantId)
      .orderBy('createdAt', descending: true)
      .limit(limit)
      .snapshots()
      .map((s) => s.docs.map(OrderModel.fromDoc).toList(growable: false));

  /// Олиб кетиш коди — `orders/{id}/private/secrets` (қоида: фақат ресторан
  /// а'зоси ва админ; курьерга ресторан оғзаки айтади).
  Stream<String?> watchPickupCode(String orderId) => _orders
      .doc(orderId)
      .collection('private')
      .doc('secrets')
      .snapshots()
      .map((d) => d.exists ? (d.data()?['pickupCode'] as String?) : null);

  // ── Ресторан а'зоси — ТЎҒРИДАН-ТЎҒРИ ёзиш (rules whitelist) ──────────
  // Профил/меню — улгуржи намунаси: server-only майдонлар (`status`,
  // `ownerUid`, рейтинг…) қоидада ёпиқ; буюртма нархи барибир серверда
  // менюдан қайта ҳисобланади (18-қоида).

  static const double _geohashPrecisionMeters = 7;

  /// Профил майдонлари (whitelist қоидадаги билан бир хил). `lat`/`lng`
  /// ўзгарса `geohash` ҳам янгиланади — серверники билан бир хил аниқлик.
  Future<void> updateProfile(String restaurantId, Map<String, dynamic> patch) {
    final data = Map<String, dynamic>.from(patch);
    final lat = data['lat'];
    final lng = data['lng'];
    if (lat is num && lng is num) {
      data['geohash'] = GeoHash.encode(lat.toDouble(), lng.toDouble(), precision: _geohashPrecisionMeters.toInt());
    }
    data['updatedAt'] = FieldValue.serverTimestamp();
    return _restaurants.doc(restaurantId).update(data);
  }

  /// Пауза: `until` — шу вақтгача; `null` — давом эттириш.
  Future<void> setPaused(String restaurantId, DateTime? until) => _restaurants.doc(restaurantId).update({
        'pausedUntil': until == null ? null : Timestamp.fromDate(until),
        'updatedAt': FieldValue.serverTimestamp(),
      });

  /// Эга ресторанини ЁПАДИ (эга 2026-12-03): `restaurantOwnerClose` — серверда эгалик ва фаол буюртма
  /// текширилади; ёпилгани харидорга кўринмайди, тарих сақланади. Хато — [RestaurantsException]
  /// (`reason`: RESTAURANT_HAS_ACTIVE_ORDERS / RESTAURANT_HAS_ACTIVE_BOOKINGS / NOT_RESTAURANT_OWNER).
  Future<void> ownerClose(String restaurantId) => _call('restaurantOwnerClose', {'restaurantId': restaurantId});

  Stream<Map<String, dynamic>?> watchPaymentDetails(String restaurantId) =>
      _restaurants.doc(restaurantId).collection('private').doc('payment').snapshots().map((d) => d.data());

  Future<void> savePaymentDetails(
    String restaurantId, {
    required String cardNumber,
    required String cardHolder,
    String qrImageUrl = '',
  }) =>
      _restaurants.doc(restaurantId).collection('private').doc('payment').set({
        'cardNumber': cardNumber,
        'cardHolder': cardHolder,
        'qrImageUrl': qrImageUrl,
        'updatedAt': FieldValue.serverTimestamp(),
      });

  /// Қайта уринишда такрорий категория яратилмасин (эга 2026-12-15 «розиман»; таомдаги каби).
  final IdempotentCreator _categoryCreator = IdempotentCreator();

  /// [id] — мавжуд категорияни янгилаш (қайта номлаш). [id] `null` — янги категория: [newId] (экранда номга
  /// боғлаб олдиндан ясалган, [NewCategoryIds]) берилса шу ID билан + таймаут, қайта уринишда категория серверда
  /// бор бўлса иккинчи ёзув юборилмайди; берилмаса — аввалгидек янги тасодифий ID.
  Future<String> upsertCategory(
    String restaurantId, {
    String? id,
    String? newId,
    required String name,
    required int sort,
  }) async {
    final col = _restaurants.doc(restaurantId).collection('menu_categories');
    final ref = id != null ? col.doc(id) : (newId != null && newId.isNotEmpty ? col.doc(newId) : col.doc());
    final data = {
      'name': name,
      'sort': sort,
      if (id == null) 'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    };
    if (id != null || newId == null || newId.isEmpty) {
      await ref.set(data, SetOptions(merge: true));
      return ref.id;
    }
    // Категорияда эга майдони йўқ: ўқиш (rules — ресторан а'зоси, йўқ ҳужжат ҳам рад этилмайди) ва тасодифий ID —
    // «ўзиники». Live rules иккинчи `set`ни рад этмайди (create/update бир шарт), лекин ортиқча ёзув ва
    // `createdAt` алмашиши ҳам бўлмасин.
    await _categoryCreator.create(
      id: newId,
      write: () => ref.set(data, SetOptions(merge: true)),
      check: () => checkOwnDoc(ref, isMine: (_) => true),
    );
    return ref.id;
  }

  /// Категорияни ўчиради; ундаги таомлар ЎЧМАЙДИ — «категориясиз»
  /// (`categoryId: ''`, мижозда «Бошқалар») бўлади. Аввал таомларда ўлик
  /// `categoryId` қолиб кетарди (эга рўйхатида категория номи йўқолар, форма
  /// эса жимгина бошқа бўлимга ўтказарди).
  Future<void> deleteCategory(String restaurantId, String id) async {
    final rest = _restaurants.doc(restaurantId);
    try {
      final snap = await rest.collection('menu_items').where('categoryId', isEqualTo: id).get();
      for (final part in MenuCategoryChoice.chunks(snap.docs)) {
        final batch = _db.batch();
        for (final d in part) {
          batch.update(d.reference, {'categoryId': MenuCategoryChoice.none, 'updatedAt': FieldValue.serverTimestamp()});
        }
        await batch.commit();
      }
    } catch (_) {
      // Қайта ўтказиш йиқилса ҳам категория ўчади: таомлар мижозда барибир
      // «Бошқалар»да чиқади (`_sections`), форма эса ўликни `none` деб олади.
    }
    await rest.collection('menu_categories').doc(id).delete();
  }

  /// Тест учун очиқ: олдиндан буюртма майдонлари патчи.
  static Map<String, Object> menuItemPreorderPatch(bool? preorderable, int leadDays, Object deleteSentinel) {
    if (preorderable == null) return const {};
    if (!preorderable) return {'preorderable': deleteSentinel, 'preorderLeadDays': deleteSentinel};
    return {'preorderable': true, 'preorderLeadDays': leadDays.clamp(0, 14)};
  }

  /// Қайта уринишда такрорий таом яратилмасин (тезлик аудити 2026-12-15, C).
  final IdempotentCreator _menuItemCreator = IdempotentCreator();

  /// [id] — мавжуд таомни янгилаш. [id] `null` — янги таом: [newId] (форма очилганда ясалган,
  /// [newFirestoreAutoId]) берилса шу ID билан + таймаут, қайта уринишда таом серверда бор бўлса иккинчи ёзув
  /// юборилмайди; берилмаса — аввалгидек янги тасодифий ID.
  Future<String> upsertMenuItem(
    String restaurantId, {
    String? id,
    String? newId,
    required String name,
    required int price,
    String description = '',
    String photoUrl = '',
    String categoryId = '',
    int sort = 0,
    bool available = true,
    DateTime? stopUntil,
    DishFacts? facts,
    List<QtyTier>? qtyTiers,
    bool? preorderable,
    int preorderLeadDays = 0,
  }) async {
    final col = _restaurants.doc(restaurantId).collection('menu_items');
    final ref = id != null ? col.doc(id) : (newId != null && newId.isNotEmpty ? col.doc(newId) : col.doc());
    final data = {
      'name': name,
      'price': price,
      'description': description,
      'photoUrl': photoUrl,
      // Қадоқлаш ҳақи олиб ташланган (D-REST-28): таҳрирда ESKI ҳужжатдаги майдон тозаланади.
      'packagingFee': FieldValue.delete(),
      'categoryId': categoryId,
      'sort': sort,
      'available': available,
      'stopUntil': stopUntil == null ? null : Timestamp.fromDate(stopUntil),
      // Фактлар: [facts] `null` — тегилмайди; берилса — киритилмагани ўчирилади.
      ...DishFacts.patch(facts, FieldValue.delete()),
      // Миқдорга чегирма (D-REST-25): `null` — тегилмайди; бўш рўйхат — майдон ўчирилади (`null` ёзилмайди,
      // rules рад этади); берилса — поғоналар.
      if (qtyTiers != null) 'qtyTiers': qtyTiers.isEmpty ? FieldValue.delete() : [for (final t in qtyTiers) t.toMap()],
      // Олдиндан буюртма таоми (эга 2026-11-27): `null` — тегилмайди; ўчиқ — майдонлар ЎЧИРИЛАДИ (`false` ёзилмайди:
      // янги майдонни билмаган rules оддий таом сақлашни рад этмасин).
      ...menuItemPreorderPatch(preorderable, preorderLeadDays, FieldValue.delete()),
      if (id == null) 'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    };
    if (id != null || newId == null || newId.isEmpty) {
      await ref.set(data, SetOptions(merge: true));
      return ref.id;
    }
    // Таомда эга майдони йўқ: ўқий олиш (rules — ресторан а'зоси) ва тасодифий ID — «ўзиники».
    await _menuItemCreator.create(
      id: newId,
      write: () => ref.set(data, SetOptions(merge: true)),
      check: () => checkOwnDoc(ref, isMine: (_) => true),
    );
    return ref.id;
  }

  // ── Курьерни кузатиш (S6) ──────────────────────────────────────────

  /// Курьернинг жонли нуқтаси (`order_courier_live/{orderId}`): мижоз ва ресторан а'золари ўқийди.
  /// Ҳужжат йўқ ёки ўқиш рад этилса (буюртма фаол эмас) — `null`; оқим узилмайди.
  Stream<CourierLive?> watchCourierLive(String orderId) => _db
      .collection('order_courier_live')
      .doc(orderId)
      .snapshots()
      .map((s) => s.exists ? CourierLive.fromMap(s.data()) : null)
      .handleError((Object _) {}, test: (_) => true);

  /// Курьер ўз нуқтасини ёзади (фақат тайинланган курьер — `firestore.rules`): сервер вақти билан.
  Future<void> publishCourierLive(
    String orderId, {
    required String courierId,
    required double lat,
    required double lng,
    double? heading,
    double? speed,
    double? accuracy,
  }) =>
      _db.collection('order_courier_live').doc(orderId).set({
        'orderId': orderId,
        'courierId': courierId,
        'lat': lat,
        'lng': lng,
        if (heading != null && heading >= 0 && heading <= 360) 'heading': heading,
        if (speed != null && speed >= 0 && speed <= 100) 'speed': speed,
        if (accuracy != null && accuracy >= 0) 'accuracy': accuracy,
        'updatedAt': FieldValue.serverTimestamp(),
      });

  // ── Мавсумлар ва Рамазон жадвали (D-REST-22/39) ────────────────────

  static const _seasonsTtl = Duration(minutes: 30);
  RestaurantSeasonsConfig? _seasons;
  DateTime? _seasonsAt;
  RamadanConfig? _ramadan;
  DateTime? _ramadanAt;

  /// `settings/restaurant_seasons`. Ҳужжат йўқ/ўқилмаса — давр йўқ (мавсумий бўлим кўринмайди; хато кешланмайди).
  Future<RestaurantSeasonsConfig> getSeasonsConfig({bool force = false}) async {
    final at = _seasonsAt;
    final cached = _seasons;
    if (!force && cached != null && at != null && DateTime.now().difference(at) < _seasonsTtl) return cached;
    try {
      final snap = await _db.collection('settings').doc('restaurant_seasons').get();
      final cfg = snap.exists ? RestaurantSeasonsConfig.fromMap(snap.data()) : RestaurantSeasonsConfig.none;
      _seasons = cfg;
      _seasonsAt = DateTime.now();
      return cfg;
    } catch (_) {
      return cached ?? RestaurantSeasonsConfig.none;
    }
  }

  /// `settings/restaurant_ramadan` (саҳарлик/ифтор). Ўқилмаса — вақт кўрсатилмайди (тахмин қилинмайди).
  Future<RamadanConfig> getRamadanConfig({bool force = false}) async {
    final at = _ramadanAt;
    final cached = _ramadan;
    if (!force && cached != null && at != null && DateTime.now().difference(at) < _seasonsTtl) return cached;
    try {
      final snap = await _db.collection('settings').doc('restaurant_ramadan').get();
      final cfg = snap.exists ? RamadanConfig.fromMap(snap.data()) : RamadanConfig.none;
      _ramadan = cfg;
      _ramadanAt = DateTime.now();
      return cfg;
    } catch (_) {
      return cached ?? RamadanConfig.none;
    }
  }
  // ── Стол бронь (S5, D-REST-23/38) ──────────────────────────────────

  static const _bookingsConfigTtl = Duration(minutes: 5);
  BookingConfig? _bookingsConfig;
  DateTime? _bookingsConfigAt;

  /// `settings/restaurant_bookings`. Ҳужжат йўқ/ўқилмаса — бронь ЎЧИҚ (хавфсиз томон, хато кешланмайди).
  Future<BookingConfig> getBookingsConfig({bool force = false}) async {
    final at = _bookingsConfigAt;
    final cached = _bookingsConfig;
    if (!force && cached != null && at != null && DateTime.now().difference(at) < _bookingsConfigTtl) return cached;
    try {
      final snap = await _db.collection('settings').doc('restaurant_bookings').get();
      final cfg = snap.exists ? BookingConfig.fromMap(snap.data()) : BookingConfig.off;
      _bookingsConfig = cfg;
      _bookingsConfigAt = DateTime.now();
      return cfg;
    } catch (_) {
      return cached ?? BookingConfig.off;
    }
  }

  /// Жорий фойдаланувчи (12 рақамли телефон; `internal` босқич синовчиси ва «менинг бронларим» калити).
  /// Тест/кириш йўқ бўлса `null`.
  static Future<String?> currentUid() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final d = (prefs.getString('user_phone') ?? '').replaceAll(RegExp(r'\D'), '');
      if (d.length == 9) return '998$d';
      return d.length >= 12 ? d : null;
    } catch (_) {
      return null;
    }
  }

  /// Мижознинг бронлари (қоида: `where userPhone == мен`), энг янгиси биринчи. Индекс: (userPhone, startAt).
  Stream<List<RestaurantBooking>> watchMyBookings(String uid, {int limit = 50}) => _db
      .collection('restaurant_bookings')
      .where('userPhone', isEqualTo: uid)
      .orderBy('startAt', descending: true)
      .limit(limit)
      .snapshots()
      .map((s) => s.docs.map(RestaurantBooking.fromDoc).toList(growable: false));

  /// Ресторан а'зоси учун — ўз рестораннинг бронлари. Индекс: (restaurantId, startAt).
  Stream<List<RestaurantBooking>> watchRestaurantBookings(String restaurantId, {int limit = 100}) => _db
      .collection('restaurant_bookings')
      .where('restaurantId', isEqualTo: restaurantId)
      .orderBy('startAt', descending: true)
      .limit(limit)
      .snapshots()
      .map((s) => s.docs.map(RestaurantBooking.fromDoc).toList(growable: false));

  /// Бронь сўрови. Идемпотент калит ҳар ЯНГИ сўров учун бир марта яратилади ([idempotencyKey]) ва тармоқ
  /// узилиб қайта юборилганда ўзгармайди. Пул ечилмайди (ҳақ ресторан қабул қилганда).
  Future<({String bookingId, int feeAmount, bool duplicate})> placeBooking({
    required String idempotencyKey,
    required String restaurantId,
    required int guests,
    required DateTime startAt,
    String note = '',
  }) async {
    final r = await _call('placeRestaurantBooking', {
      'idempotencyKey': idempotencyKey,
      'restaurantId': restaurantId,
      'guests': guests,
      'startAtMs': startAt.millisecondsSinceEpoch,
      'note': note,
    });
    return (
      bookingId: (r['bookingId'] ?? '').toString(),
      feeAmount: (r['feeAmount'] as num?)?.toInt() ?? 0,
      duplicate: r['duplicate'] == true,
    );
  }

  Future<void> guestCancelBooking(String bookingId) => _call('cancelRestaurantBooking', {'bookingId': bookingId});

  /// Ресторан қабул қилади — ҳақ ресторан ҳамёнидан ечилади (етмаса `RESTAURANT_WALLET_INSUFFICIENT`).
  Future<void> acceptBooking(String bookingId) => _call('restaurantAcceptBooking', {'bookingId': bookingId});

  Future<void> rejectBooking(String bookingId, {String reason = ''}) =>
      _call('restaurantRejectBooking', {'bookingId': bookingId, 'reason': reason});

  /// Қабулдан кейин ресторан бекор қилади — ҳақ ҚАЙТМАЙДИ, бекор қилиш ресторан ҳисобида белгиланади.
  Future<bool> restaurantCancelBooking(String bookingId, {String reason = ''}) async {
    final r = await _call('restaurantCancelBooking', {'bookingId': bookingId, 'reason': reason});
    return r['bookingsDisabled'] == true;
  }
  // ── Бўлимлар (S3, D-REST-33) ───────────────────────────────────────

  /// Бир бўлим учун ўқиладиган таомлар чегараси (клиентда тартибланади). Ошса — рўйхат тўлиқ эмас
  /// (`SectionDishesResult.truncated`); бунда серверда бўлим бўйича тартибланган индекс керак (PROPOSED).
  static const sectionDishLimit = 200;

  static const _sectionsConfigTtl = Duration(minutes: 5);
  RestaurantSectionsConfig? _sectionsConfig;
  DateTime? _sectionsConfigAt;

  /// `settings/restaurant_sections`. Ҳужжат йўқ ёки ўқилмаса — ҳамма бўлим ЎЧИҚ (хавфсиз томон).
  Future<RestaurantSectionsConfig> getSectionsConfig({bool force = false}) async {
    final at = _sectionsConfigAt;
    final cached = _sectionsConfig;
    if (!force && cached != null && at != null && DateTime.now().difference(at) < _sectionsConfigTtl) {
      return cached;
    }
    try {
      final snap = await _db.collection('settings').doc('restaurant_sections').get();
      final cfg = snap.exists ? RestaurantSectionsConfig.fromMap(snap.data()) : RestaurantSectionsConfig.off;
      _sectionsConfig = cfg;
      _sectionsConfigAt = DateTime.now();
      return cfg;
    } catch (_) {
      return cached ?? RestaurantSectionsConfig.off;
    }
  }

  /// Бўлимдаги таомлар — БИТТА сўров: `sections array-contains` + `geo4 in` (мижоз атрофидаги
  /// 4 белгили geohash катаклари, ресторанлар рўйхати билан бир хил). Рўйхат бир марта ўқилади
  /// (оқим эмас — арзонроқ, тортиб янгиланади). Индекс: (sections, geo4).
  Future<SectionDishesResult> fetchSectionDishes(
    RestaurantSection section, {
    required double lat,
    required double lng,
    int limit = sectionDishLimit,
  }) async {
    final cells = GeoHash.neighborsForRadius(lat, lng, precision: 4);
    final snap = await _db
        .collection('restaurant_dish_index')
        .where('sections', arrayContains: section.key)
        .where('geo4', whereIn: cells)
        .limit(limit)
        .get();
    final dishes = [for (final d in snap.docs) SectionDish.fromDoc(d)].where((d) => d.restaurantId.isNotEmpty && d.itemId.isNotEmpty).toList();
    return SectionDishesResult(dishes, truncated: snap.size >= limit);
  }

  // ── Кухналар (D-REST-24) ───────────────────────────────────────────

  static const _cuisineTtl = Duration(minutes: 10);
  List<Cuisine>? _cuisinesCache;
  DateTime? _cuisinesAt;

  /// Танлаш мумкин кухналар (яширилмаган). Рўйхат кичик ва кам ўзгаради —
  /// форма очилган сайин ўқимаслик учун [_cuisineTtl] кэш (36-қоида: ўқишлар/фойдаланувчи).
  Future<List<Cuisine>> listCuisines({bool force = false}) async {
    final at = _cuisinesAt;
    final cached = _cuisinesCache;
    if (!force && cached != null && at != null && DateTime.now().difference(at) < _cuisineTtl) {
      return cached;
    }
    final snap = await _db.collection('restaurant_cuisines').limit(500).get();
    final list = snap.docs.map(Cuisine.fromDoc).where((c) => !c.hidden).toList();
    _cuisinesCache = list;
    _cuisinesAt = DateTime.now();
    return list;
  }

  /// Сотувчи ўз кухна номини қўшади (ёки бор бўлса — ўшани олади). Сервер
  /// дубликатни нормаллаштириб топади; кунлик лимит — `CUISINE_RATE_LIMIT`.
  Future<Cuisine> addCuisine({required String restaurantId, required String name, required String group}) async {
    final r = await _call('restaurantAddCuisine', {'restaurantId': restaurantId, 'name': name, 'group': group});
    _cuisinesCache = null; // навбатдаги ўқишда янги рўйхат
    return Cuisine(
      id: (r['id'] ?? '') as String,
      name: (r['name'] ?? name) as String,
      group: (r['group'] ?? group) as String,
    );
  }

  Future<void> setItemAvailability(String restaurantId, String id, {required bool available, DateTime? stopUntil}) =>
      _restaurants.doc(restaurantId).collection('menu_items').doc(id).update({
        'available': available,
        'stopUntil': stopUntil == null ? null : Timestamp.fromDate(stopUntil),
        'updatedAt': FieldValue.serverTimestamp(),
      });

  Future<void> deleteMenuItem(String restaurantId, String id) =>
      _restaurants.doc(restaurantId).collection('menu_items').doc(id).delete();

  // ── Callable'лар ───────────────────────────────────────────────────

  Future<Map<String, dynamic>> _call(String name, Map<String, dynamic> data) async {
    try {
      final res = await _fn.httpsCallable(name).call<dynamic>(data);
      final raw = res.data;
      return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    } on FirebaseFunctionsException catch (e) {
      final details = e.details is Map ? Map<String, dynamic>.from(e.details as Map) : null;
      final reason = (details?['code'] ?? e.message ?? e.code).toString();
      throw RestaurantsException(e.code, reason, e.message ?? e.code, details: details);
    }
  }

  static const _testerAccessTtl = Duration(minutes: 5);
  RestaurantTesterAccess? _testerAccess;
  String? _testerAccessUid;
  DateTime? _testerAccessAt;

  /// Тест учун: `getRestaurantsAccess({features: true})` жавоби (callable ўрнига).
  @visibleForTesting
  static Future<Map<String, dynamic>> Function()? testerAccessOverride;

  /// INTERNAL бронь/бўлимлар шу фойдаланувчига очиқми — СЕРВЕР айтади (махфийлик 2-қисм S3, эга 2026-12-15;
  /// шартнома §4.4: `getRestaurantsAccess({features: true})`). Илова `settings/*.testerIds`ни ЎҚИМАЙДИ.
  /// Чақирилади фақат бирор босқич `internal` бўлса ([needed]) ва телефон билан кирилган бўлса ([uid]); меҳмон —
  /// [RestaurantTesterAccess.none] (фақат `public`). Сеанс кеши [_testerAccessTtl]; хато — кеш ёки ёпиқ томон.
  Future<RestaurantTesterAccess> getTesterAccess({required String? uid, bool needed = true, bool force = false}) async {
    if (!needed || uid == null || uid.isEmpty) return RestaurantTesterAccess.none;
    final at = _testerAccessAt;
    final cached = _testerAccess;
    if (!force && cached != null && at != null && _testerAccessUid == uid && DateTime.now().difference(at) < _testerAccessTtl) {
      return cached;
    }
    try {
      final o = testerAccessOverride;
      final r = o != null ? await o() : await _call('getRestaurantsAccess', const {'features': true});
      final access = RestaurantTesterAccess.fromMap(r);
      _testerAccess = access;
      _testerAccessUid = uid;
      _testerAccessAt = DateTime.now();
      return access;
    } catch (e) {
      debugPrint('[RestaurantsRepository] RESTAURANT_TESTER_ACCESS_FAILED: $e');
      return _testerAccessUid == uid ? (cached ?? RestaurantTesterAccess.none) : RestaurantTesterAccess.none;
    }
  }

  /// INTERNAL босқич (42-қоида): модул «Тез кунда» бўлса ҳам синовчи кира
  /// оладими. Хато — ёпиқ томонга.
  Future<bool> hasAccess() async {
    try {
      return (await _call('getRestaurantsAccess', const {}))['allowed'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<DeliveryQuote> quoteDelivery({
    required String restaurantId,
    required double lat,
    required double lng,
    int itemsTotal = 0,
    DateTime? scheduledFor,
  }) async =>
      DeliveryQuote.fromMap(await _call('quoteRestaurantDelivery', {
        'restaurantId': restaurantId,
        'lat': lat,
        'lng': lng,
        'itemsTotal': itemsTotal,
        // Олдиндан буюртма: тунги коэффициент етказиш вақтига қараб (S4b).
        if (scheduledFor != null) 'scheduledForMs': scheduledFor.millisecondsSinceEpoch,
      }));

  Future<PlaceOrderResult> placeOrder({
    required String idempotencyKey,
    required String restaurantId,
    required List<Map<String, dynamic>> items,
    required String fulfillmentMode,
    required String foodPaymentMethod,
    required String deliveryPaymentMethod,
    String address = '',
    double? lat,
    double? lng,
    String note = '',
    int utensils = 0,
    String userName = '',
    DateTime? scheduledFor,
  }) async =>
      PlaceOrderResult.fromMap(await _call('placeRestaurantOrder', {
        if (scheduledFor != null) 'scheduledForMs': scheduledFor.millisecondsSinceEpoch,
        'idempotencyKey': idempotencyKey,
        'restaurantId': restaurantId,
        'items': items,
        'fulfillmentMode': fulfillmentMode,
        'foodPaymentMethod': foodPaymentMethod,
        'deliveryPaymentMethod': deliveryPaymentMethod,
        'address': address,
        if (lat != null) 'lat': lat,
        if (lng != null) 'lng': lng,
        'note': note,
        'utensils': utensils,
        'userName': userName,
      }));

  Future<void> markPaid(String orderId) =>
      _call('customerMarkRestaurantOrderPaid', {'orderId': orderId});

  Future<void> cancel(String orderId, {String reason = ''}) =>
      _call('customerCancelRestaurantOrder', {'orderId': orderId, 'reason': reason});

  /// Етказилган буюртмадаги таомларга баҳо (D-REST-18): `itemId → 1..5`. Сервер идемпотент:
  /// баҳоси бор таом ўтказиб юборилади. Қайтади: янги сақланган таомлар идентификаторлари.
  Future<List<String>> submitDishRatings(String orderId, Map<String, int> stars) async {
    final r = await _call('submitDishRatings', {
      'orderId': orderId,
      'ratings': [for (final e in stars.entries) {'itemId': e.key, 'stars': e.value}],
    });
    final saved = r['saved'];
    return saved is List ? saved.map((e) => e.toString()).toList() : const [];
  }

  /// Ресторан менюсидаги таомларнинг баҳо агрегатлари: `itemId → DishStats`. Меню очилганда БИР марта
  /// ўқилади (ҳар таом учун алоҳида эмас — 37-қоида); хато бўлса меню баҳосиз кўрсатилади.
  /// Битта таом (тафсилот варағи лентадан очилганда): ҳужжат йўқ бўлса `null`.
  Future<MenuItem?> getMenuItem(String restaurantId, String itemId) async {
    final d = await _restaurants.doc(restaurantId).collection('menu_items').doc(itemId).get();
    return d.exists ? MenuItem.fromDoc(d) : null;
  }

  /// Битта таомнинг баҳо агрегати (ҳамма таом эмас — 500 ҳужжат ўқилмайди); ҳужжат йўқ — [DishStats.empty].
  Future<DishStats> getDishStat(String restaurantId, String itemId) async {
    final d = await _restaurants.doc(restaurantId).collection('menu_item_stats').doc(itemId).get();
    return d.exists ? DishStats.fromMap(d.data()) : DishStats.empty;
  }

  Future<Map<String, DishStats>> getDishStats(String restaurantId) async {
    final snap = await _restaurants.doc(restaurantId).collection('menu_item_stats').limit(500).get();
    return {for (final d in snap.docs) d.id: DishStats.fromMap(d.data())};
  }

  // ── Ресторан (а'зо) ────────────────────────────────────────────────

  /// [requestId] — бир форма учун бир калит (C-2): қайта юборишда иккинчи ресторан
  /// яратилмайди. Бўш — юборилмайди (эски сервер номаълум майдонни эътиборсиз қолдиради).
  Future<Map<String, dynamic>> register(
    Map<String, dynamic> payload, {
    String requestId = '',
  }) =>
      _call('restaurantRegister', {
        ...payload,
        if (requestId.isNotEmpty) 'requestId': requestId,
        ...ServiceConfigHolder.moduleGeoField,
      });

  Future<Map<String, dynamic>> accept(String orderId, {int? prepTimeMin}) =>
      _call('restaurantAcceptOrder', {
        'orderId': orderId,
        if (prepTimeMin != null) 'prepTimeMin': prepTimeMin,
      });

  /// Рад: [reasonCode] — [RestaurantRejectReason.restaurantChoices] дан (сервер ҳам текширади,
  /// нотўғри — `other`); [reason] — ихтиёрий изоҳ (ресторан сўзи, таржима қилинмайди).
  Future<void> reject(String orderId, {String reasonCode = 'other', String reason = ''}) =>
      _call('restaurantRejectOrder', {'orderId': orderId, 'reasonCode': reasonCode, 'reason': reason});

  /// Мижознинг ФАОЛ ресторан буюртмалари (бош саҳифа «фаол буюртма» карточкаси, эга 2026-11-29).
  /// Сўров: `userPhone ==` (қоида: эгаси) + `createdAt desc` — МАВЖУД композит индекс
  /// (`userPhone, createdAt desc`, firestore.indexes.json); тур ва фаол ҳолат — клиентда
  /// ([RestaurantOrderStatus.isActive]). Фаол буюртма доим энг янгилари орасида бўлади.
  Stream<List<OrderModel>> watchMyActiveOrders(String uid, {int limit = 20}) => _orders
      .where('userPhone', isEqualTo: uid)
      .orderBy('createdAt', descending: true)
      .limit(limit)
      .snapshots()
      .map((s) => s.docs
          .map(OrderModel.fromDoc)
          .where((o) => o.isRestaurant && RestaurantOrderStatus.isActive(o.restaurantStatus))
          .toList(growable: false));

  Future<void> markReady(String orderId) =>
      _call('restaurantMarkReady', {'orderId': orderId});

  Future<void> confirmPayment(String orderId) =>
      _call('restaurantConfirmPayment', {'orderId': orderId});

  Future<void> markDelivered(String orderId) =>
      _call('restaurantMarkDelivered', {'orderId': orderId});

  /// «Етказилмади» бўйича ресторан қарори (мижоз муддатида жавоб бермаганда):
  /// [failed] `true` — етказилмади деб ёпилади, `false` — курьер етказишни давом эттиради.
  /// Сервер муддат ўтмаган бўлса `DECISION_NOT_YET` қайтаради.
  Future<void> resolveDeliveryFailed(String orderId, {required bool failed}) =>
      _call('restaurantResolveDeliveryFailed', {
        'orderId': orderId,
        'decision': failed ? 'failed' : 'continue',
      });

  /// Курьер қайтарган буюртмани қабул қилиш — курьер экранидаги 6 хонали код.
  /// (Топшириш тури: [HandoverStart] — `../domain/handover.dart`.)
  Future<void> acceptReturn(String orderId, {required String code}) =>
      _call('restaurantAcceptReturn', {'orderId': orderId, 'code': code});

  // ── Курьер ─────────────────────────────────────────────────────────

  /// Топширишни бошлаш (эга, 2026-10-31). [target]: `courier` ёки `seller`.
  /// Олишдан олдин — сервер дарҳол қўйиб юборади (`released: true`), акс ҳолда
  /// 6 хонали код қайтади (`code`, `expiresAtMs`).
  Future<HandoverStart> startHandover(String orderId, {required String target, double? lat, double? lng}) async {
    final m = await _call('courierStartRestaurantHandover', {
      'orderId': orderId,
      'target': target,
      if (lat != null && lng != null) 'lat': lat,
      if (lat != null && lng != null) 'lng': lng,
    });
    return HandoverStart.fromMap(m);
  }

  Future<void> cancelHandover(String orderId) =>
      _call('courierCancelRestaurantHandover', {'orderId': orderId});

  /// Бошқа курьердан олиш: унинг экранидаги код ва ўз GPS'ингиз (custody жойи).
  Future<String> acceptHandover({required String code, required double lat, required double lng}) async {
    final m = await _call('courierAcceptRestaurantHandover', {'code': code, 'lat': lat, 'lng': lng});
    return (m['orderId'] ?? '') as String;
  }

  Future<List<NearbyRestaurantOrder>> listNearby({double? lat, double? lng, int? radiusKm}) async {
    final data = await _call('listNearbyRestaurantOrders', {
      if (lat != null) 'lat': lat,
      if (lng != null) 'lng': lng,
      if (radiusKm != null) 'radiusKm': radiusKm,
    });
    final raw = (data['orders'] as List?) ?? const [];
    return [
      for (final m in raw.whereType<Map>())
        NearbyRestaurantOrder.fromMap(Map<String, dynamic>.from(m)),
    ];
  }

  Future<Map<String, dynamic>> claim(String orderId) =>
      _call('courierClaimRestaurantOrder', {'orderId': orderId});

  Future<void> pickup(String orderId, {required String pickupCode}) =>
      _call('courierPickupRestaurantOrder', {'orderId': orderId, 'pickupCode': pickupCode});

  Future<void> arrive(String orderId) =>
      _call('courierArriveRestaurantOrder', {'orderId': orderId});

  Future<Map<String, dynamic>> complete(
    String orderId, {
    required bool delivered,
    String failReason = 'other',
  }) =>
      _call('courierCompleteRestaurantDelivery', {
        'orderId': orderId,
        'outcome': delivered ? 'delivered' : 'failed',
        'failReason': failReason,
      });

  Future<void> setBuyoutPrefs({required bool enabled, required int limit}) =>
      _call('courierSetBuyoutPrefs', {'buyoutEnabled': enabled, 'buyoutLimit': limit});

  /// Курьернинг выкуп созламаси — `restaurant_courier_prefs/{uid}` (қоида:
  /// фақат ўзи ва админ ўқийди; ёзиш — фақат CF). Йўқ бўлса `null`.
  Future<CourierBuyoutPrefs?> getBuyoutPrefs(String courierUid) async {
    if (courierUid.isEmpty) return null;
    final d = await _db.collection('restaurant_courier_prefs').doc(courierUid).get();
    if (!d.exists) return null;
    final m = d.data() ?? const <String, dynamic>{};
    return CourierBuyoutPrefs(
      enabled: m['buyoutEnabled'] == true,
      limit: (m['buyoutLimit'] as num?)?.toInt() ?? 0,
    );
  }

  // ── Админ ──────────────────────────────────────────────────────────

  Future<void> adminSetStatus(String restaurantId, String status, {String reason = ''}) =>
      _call('adminSetRestaurantStatus', {
        'restaurantId': restaurantId,
        'status': status,
        'reason': reason,
      });
}
