import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../core/service_config_holder.dart';
import '../models/order_model.dart';

/// `orders` collection (non, ulgurji, kafe-restoran buyurtmalari).
///
/// Олиб ташланган «Овқат» буюртмалари (`type:'food'`) рўйхатлардан шу ерда
/// чиқарилади — [OrderModel.isRemovedFoodOrder].
class OrdersRepository {
  OrdersRepository({FirebaseFirestore? db})
      : _db = db ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _col =>
      _db.collection('orders');

  DocumentReference<Map<String, dynamic>> get _appSettings =>
      _db.collection('settings').doc('app');

  static List<OrderModel> _visible(
          Iterable<DocumentSnapshot<Map<String, dynamic>>> docs) =>
      docs
          .map(OrderModel.fromDoc)
          .where((o) => !o.isRemovedFoodOrder)
          .toList();

  /// Foydalanuvchining oxirgi buyurtmalari. Telefon turli formatda yozilishi
  /// mumkin bo'lgani uchun aliaslar bo'yicha qidiramiz.
  ///
  /// Bug (аудит H8, 2026-12-07). Symptom: «охирги» буюртмалар ўрнига тасодифий 20 таси. Root cause: `orderBy` йўқ эди —
  /// Firestore [limit] ни ҳужжат id тартибида оларди, кейин клиент фақат ўша 20 тасини саралар эди. Fix: сервер
  /// тартиби `createdAt desc` (индекс `orders (userPhone ASC, createdAt DESC)` — `firestore.indexes.json`да бор,
  /// [recentByPhone] ҳам шуни ишлатади; `whereIn` тенглик каби шу индексни ишлатади). Индекс йўқ/қурилмоқда
  /// (`failed-precondition`) — аввалги сўров + клиент саралаши (экран бузилмайди).
  Future<List<OrderModel>> recentByUser(
    List<String> phoneAliases, {
    int limit = 20,
  }) async {
    if (phoneAliases.isEmpty) return const [];
    final byUser = _col.where('userPhone', whereIn: phoneAliases);
    final snap = await withIndexFallback(
      () => byUser.orderBy('createdAt', descending: true).limit(limit).get(),
      () => byUser.limit(limit).get(),
      tag: 'ORDERS_RECENT_INDEX_MISSING',
    );
    return sortOrdersNewestFirst(_visible(snap.docs));
  }

  /// Тартибли сўров композит индекс талаб қилади; индекс йўқ/қурилмоқда (`failed-precondition`) бўлса — [fallback].
  /// Бошқа хатолар юқорига чиқади (жим ютилмайди).
  @visibleForTesting
  static Future<T> withIndexFallback<T>(
    Future<T> Function() ordered,
    Future<T> Function() fallback, {
    String tag = 'INDEX_MISSING',
  }) async {
    try {
      return await ordered();
    } on FirebaseException catch (e) {
      if (e.code != 'failed-precondition') rethrow;
      debugPrint('[Orders] $tag: fallback without orderBy');
      return fallback();
    }
  }

  /// Энг янгиси олдин; вақти йўқлари охирида (тест учун очиқ).
  @visibleForTesting
  static List<OrderModel> sortOrdersNewestFirst(List<OrderModel> list) {
    list.sort((a, b) {
      final at = a.createdAt;
      final bt = b.createdAt;
      if (at == null && bt == null) return 0;
      if (at == null) return 1;
      if (bt == null) return -1;
      return bt.compareTo(at);
    });
    return list;
  }

  /// Foydalanuvchi buyurtmalarini real-vaqtda kuzatish (Buyurtmalar ekrani).
  /// Telefon aliaslari bo'yicha, eng yangi birinchi.
  Stream<List<OrderModel>> watchByUser(
    List<String> phoneAliases, {
    int limit = 50,
  }) {
    if (phoneAliases.isEmpty) {
      return Stream.value(const <OrderModel>[]);
    }
    // Аудит (2026-12-07, очиқ банд 4): [recentByUser] даги хато шу ерда ҳам эди — `orderBy`сиз [limit] ҳужжат id
    // тартибида олинарди, [limit] дан кўп буюртмаси бор мижоз энг янгиларини кўрмасди. Индекс
    // `orders (userPhone ASC, createdAt DESC)` бор; йўқ/қурилмоқда бўлса — аввалги сўров + клиент саралаши.
    final byUser = _col.where('userPhone', whereIn: phoneAliases);
    return streamWithIndexFallback(
      () => byUser.orderBy('createdAt', descending: true).limit(limit).snapshots(),
      () => byUser.limit(limit).snapshots(),
      tag: 'ORDERS_WATCH_INDEX_MISSING',
    ).map((snap) => sortOrdersNewestFirst(_visible(snap.docs)));
  }

  /// [withIndexFallback] нинг жонли оқим шакли: тартибли оқим `failed-precondition` (индекс йўқ) берса — бир марта
  /// [fallback] оқимига ўтилади (обуначи хатони кўрмайди). Бошқа хатолар обуначига етади.
  @visibleForTesting
  static Stream<T> streamWithIndexFallback<T>(
    Stream<T> Function() ordered,
    Stream<T> Function() fallback, {
    String tag = 'INDEX_MISSING',
  }) {
    late final StreamController<T> out;
    StreamSubscription<T>? sub;
    var switched = false;
    void listenTo(Stream<T> source) {
      late final StreamSubscription<T> me;
      me = sub = source.listen(
        out.add,
        onError: (Object e, StackTrace st) {
          if (!switched && e is FirebaseException && e.code == 'failed-precondition') {
            switched = true;
            debugPrint('[Orders] $tag: fallback without orderBy');
            final old = sub;
            listenTo(fallback());
            unawaited(old?.cancel());
            return;
          }
          out.addError(e, st);
        },
        // Захирага ўтилгач эски оқимнинг якуни натижани ёпмасин.
        onDone: () {
          if (identical(sub, me)) unawaited(out.close());
        },
      );
    }

    out = StreamController<T>(
      onListen: () => listenTo(ordered()),
      onPause: () => sub?.pause(),
      onResume: () => sub?.resume(),
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }

  /// Bir martalik buyurtma o'qish (kuryer flow yoki detail screen uchun).
  Future<OrderModel?> getById(String id) async {
    if (id.isEmpty) return null;
    final snap = await _col.doc(id).get();
    if (!snap.exists) return null;
    return OrderModel.fromDoc(snap);
  }

  /// Жонли кузатиш (эга 2026-12-03: супермаркет буюртма экрани ўзи янгилансин) — битта ҳужжат; экран ёпилганда
  /// обуна бекор қилинади (36-банд). Rules: `get` билан бир хил (харидор ўз буюртмаси).
  Stream<OrderModel?> watchById(String id) {
    if (id.isEmpty) return Stream.value(null);
    return _col.doc(id).snapshots().map((s) => s.exists ? OrderModel.fromDoc(s) : null);
  }

  /// Bir nechta buyurtmani parallel o'qish — kuryer marshrutidagi tartiblanган
  /// orderIds bo'yicha. Topilmaganlari o'tkazib yuboriladi.
  Future<List<OrderModel>> getByIds(List<String> ids) async {
    if (ids.isEmpty) return const [];
    final snaps = await Future.wait(ids.map((id) => _col.doc(id).get()));
    return [
      for (final s in snaps)
        if (s.exists) OrderModel.fromDoc(s),
    ];
  }

  /// Kuryer buyurtmani yetkazganini belgilash.
  Future<void> markDelivered({
    required String orderId,
    required String courierId,
  }) async {
    if (orderId.isEmpty) return;
    await _col.doc(orderId).update({
      'status': 'delivered',
      'deliveredAt': FieldValue.serverTimestamp(),
      'courierId': courierId,
    });
  }

  /// Нон buyurtmasi yaratish. Tayyor map қабул қилинади — pricing/extras
  /// caller тарафда йиғилади. Reference қайтарилади (id кейинги
  /// `BalanceService` чақириқлари учун керак).
  /// Direct write — use only for admin/test purposes.
  Future<DocumentReference<Map<String, dynamic>>> createBreadOrder(
      Map<String, dynamic> data) async {
    return _col.add({...data, ...ServiceConfigHolder.reportStamp()});
  }

  /// Админ навбати: охирги buyurtmalar (`createdAt` бўйича). Индекс — фақат
  /// `createdAt` (Firestore default single-field).
  Stream<List<OrderModel>> watchRecentOrders({int limit = 100}) {
    return _col
        .orderBy('createdAt', descending: true)
        .limit(limit)
        .snapshots()
        .map((s) => _visible(s.docs));
  }

  /// Админ курьер доскаси: `ready` статусдаги барча буюртмалар (тўлиқ ҳужжат).
  /// Фақат staff учун — `orders` қоидаси курьерга бу рўйхатни бермайди;
  /// курьер иловаси `CourierRouteService.listReadyOrders`ни ишлатади.
  Stream<List<OrderModel>> watchReadyOrders() {
    return _col
        .where('status', isEqualTo: 'ready')
        .snapshots()
        .map((snap) {
          final list = _visible(snap.docs);
          list.sort((a, b) {
            final ta = a.createdAt;
            final tb = b.createdAt;
            if (ta == null && tb == null) return 0;
            if (ta == null) return 1;
            if (tb == null) return -1;
            return tb.compareTo(ta);
          });
          return list;
        });
  }

  /// Буюртма `status`ини ўзгартириш (админ ёки рухсатли client).
  Future<void> setOrderStatus(String orderId, String status) async {
    if (orderId.isEmpty) return;
    await _col.doc(orderId).update(_statusPatch(status));
  }

  /// Бир неchta buyurtma statusini bir vaqtda (admin ustun tugmasi).
  Future<void> setOrderStatusBatch(List<String> orderIds, String status) async {
    final ids = orderIds.where((id) => id.isNotEmpty).toList(growable: false);
    if (ids.isEmpty) return;
    const chunkSize = 450;
    for (var i = 0; i < ids.length; i += chunkSize) {
      final batch = _db.batch();
      final end = math.min(i + chunkSize, ids.length);
      for (var j = i; j < end; j++) {
        batch.update(_col.doc(ids[j]), _statusPatch(status));
      }
      await batch.commit();
    }
  }

  Map<String, dynamic> _statusPatch(String status) {
    final data = <String, dynamic>{
      'status': status,
      'statusUpdatedAt': FieldValue.serverTimestamp(),
    };
    final fs = _legacyStatusToFulfillment(status);
    if (fs != null) {
      data['fulfillmentStatus'] = fs;
    }
    if (status == 'in_delivery') {
      data['inDeliveryAt'] = FieldValue.serverTimestamp();
      data['fulfillmentStatus'] = 'courier_picked';
    }
    if (status == 'delivered') {
      data['deliveredAt'] = FieldValue.serverTimestamp();
      data['fulfillmentStatus'] = 'completed';
      data['paymentStatus'] = 'paid';
    }
    if (status == 'rejected') {
      data['rejectedAt'] = FieldValue.serverTimestamp();
      data['fulfillmentStatus'] = 'cancelled';
    }
    if (status == 'accepted' || status == 'ready') {
      data['fulfillmentStatus'] = 'confirmed';
      if (status == 'accepted') {
        data['confirmedAt'] = FieldValue.serverTimestamp();
      }
    }
    if (status == 'new') {
      data['fulfillmentStatus'] = 'pending';
    }
    return data;
  }

  static String? _legacyStatusToFulfillment(String status) {
    switch (status) {
      case 'new':
        return 'pending';
      case 'accepted':
      case 'ready':
        return 'confirmed';
      case 'in_delivery':
        return 'courier_picked';
      case 'delivered':
        return 'completed';
      case 'rejected':
      case 'cancelled':
        return 'cancelled';
      default:
        return null;
    }
  }

  /// Bir foydalanuvchining oxirgi buyurtmalari (telefon raqami bo'yicha).
  /// `recentByUser` дан фарқли — бу йерда индексланган `orderBy` ишлатилади.
  Future<List<OrderModel>> recentByPhone(
    String phone, {
    int limit = 20,
  }) async {
    if (phone.isEmpty) return const [];
    final snap = await _col
        .where('userPhone', isEqualTo: phone)
        .orderBy('createdAt', descending: true)
        .limit(limit)
        .get();
    return List.unmodifiable(_visible(snap.docs));
  }

  /// Жараёнда муваффақиятсизлик бўлганда оrder ҳужжатини ўчириш (atomicity).
  Future<void> deleteOrderRef(
      DocumentReference<Map<String, dynamic>> ref) async {
    try {
      await ref.delete();
    } catch (_) {}
  }

  /// `auto` — янги буюртма автомат «Қабул». `manual` — админ қўлда.
  Stream<String> watchOrderAcceptMode() {
    return _appSettings.snapshots().map((snap) {
      final mode = snap.data()?['orderAcceptMode'] as String? ?? 'manual';
      return mode == 'auto' ? 'auto' : 'manual';
    });
  }

  /// `auto` — қабулдан кейин автомат «Тайёр». `manual` — админ қўлда.
  Stream<String> watchOrderReadyMode() {
    return _appSettings.snapshots().map((snap) {
      final mode = snap.data()?['orderReadyMode'] as String? ?? 'manual';
      return mode == 'auto' ? 'auto' : 'manual';
    });
  }

  Stream<OrderFlowModes> watchOrderFlowModes() {
    return _appSettings.snapshots().map((snap) {
      final d = snap.data();
      String norm(String? v) => v == 'auto' ? 'auto' : 'manual';
      return OrderFlowModes(
        accept: norm(d?['orderAcceptMode'] as String?),
        ready: norm(d?['orderReadyMode'] as String?),
      );
    });
  }

  Future<void> setOrderAcceptMode(String mode) async {
    final v = mode == 'auto' ? 'auto' : 'manual';
    await _appSettings.set({
      'orderAcceptMode': v,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> setOrderReadyMode(String mode) async {
    final v = mode == 'auto' ? 'auto' : 'manual';
    await _appSettings.set({
      'orderReadyMode': v,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  /// Админ тарихи: шу санадан олдин яратилган якунланган буюртмалар
  /// админ устунларида кўрсатилмайди (базадан ўчирилмайди).
  /// `null` — чегара йўқ, ҳаммаси кўринади.
  Stream<DateTime?> watchAdminOrderHistoryFrom() {
    return _appSettings.snapshots().map((snap) {
      final v = snap.data()?['adminOrderHistoryFrom'];
      return v is Timestamp ? v.toDate() : null;
    });
  }

  Future<void> setAdminOrderHistoryFrom(DateTime? from) async {
    await _appSettings.set({
      'adminOrderHistoryFrom':
          from == null ? FieldValue.delete() : Timestamp.fromDate(from),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }
}

/// Буюртма Kanban: қабул / тайёр автомат ёки қўлда.
class OrderFlowModes {
  const OrderFlowModes({this.accept = 'manual', this.ready = 'manual'});

  final String accept;
  final String ready;

  bool get acceptAuto => accept == 'auto';
  bool get readyAuto => ready == 'auto';
}
