import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';

import '../core/utils/crash_report.dart';
import '../core/utils/formatters.dart';
import '../models/intercity_booking.dart';
import '../services/notification_delivery.dart';

/// Қайтариладиган специфик хатолар — UI улар орқали аниқ snackbar кўрсатади.
class IntercityBookingException implements Exception {
  const IntercityBookingException(this.kind, this.message);

  final IntercityBookingErrorKind kind;
  final String message;

  /// Фойдаланувчига кўрсатиладиган lang калити — брон варағи ҳам, AI амали ҳам шу ЯГОНА жадвалдан
  /// (эга 2026-12-15; аввал контроллер ичида эди).
  String get l10nKey => switch (kind) {
        IntercityBookingErrorKind.alreadyBooked => 'booking_already_active',
        IntercityBookingErrorKind.alreadyActive => 'booking_already_active',
        IntercityBookingErrorKind.notEnoughSeats => 'not_enough_seats',
        IntercityBookingErrorKind.driverInactive => 'ride_not_accepting',
        IntercityBookingErrorKind.driverNotFound => 'driver_profile_not_found',
        IntercityBookingErrorKind.permissionDenied => 'booking_permission_denied',
        IntercityBookingErrorKind.unknown => message,
      };

  @override
  String toString() => 'IntercityBookingException($kind, $message)';
}

enum IntercityBookingErrorKind {
  notEnoughSeats,
  driverInactive,
  driverNotFound,
  alreadyBooked,
  alreadyActive,
  permissionDenied,
  unknown,
}

/// Шаҳарлараро бронлар билан ишлайдиган репозиторий.
///
/// Жорий вазифалар:
///   - **Ишончли бронь яратиш** (`createBooking`) — Firestore transaction:
///     1. ҳайдовчининг бўш ўринлари камайтирилади (агар реал ҳужжат бўлса)
///     2. `intercity_bookings/{id}` ҳужжати яратилади
///     3. `intercity_drivers/{driverId}/clients/{userPhone}` aggregation
///        increment qilinadi
///     4. `notifications` ёзилади — ҳайдовчи телефонига push (FCMService listener)
///   - **Мижознинг охирги бронлари** (`watchByUser`)
///   - **Бронни бекор қилиш** (`cancelBooking`) — seat реверт + counters decrement
class IntercityBookingsRepository {
  IntercityBookingsRepository({FirebaseFirestore? db, FirebaseFunctions? functions})
      : _db = db ?? FirebaseFirestore.instance,
        _functions = functions ?? FirebaseFunctions.instance;

  final FirebaseFirestore _db;
  final FirebaseFunctions _functions;

  CollectionReference<Map<String, dynamic>> get _bookings =>
      _db.collection('intercity_bookings');

  CollectionReference<Map<String, dynamic>> get _drivers =>
      _db.collection('intercity_drivers');

  /// CF хатосини UI тушунадиган [IntercityBookingErrorKind]га айлантиради.
  static IntercityBookingException _mapFunctionsError(
      FirebaseFunctionsException e) {
    final detail = (e.message ?? '').trim();
    switch (detail) {
      case 'not_enough_seats':
        return const IntercityBookingException(
            IntercityBookingErrorKind.notEnoughSeats, 'Бўш ўринлар етарли эмас');
      case 'driver_inactive':
        return const IntercityBookingException(
            IntercityBookingErrorKind.driverInactive, 'Бу рейс энди қабул қилмайди');
      case 'driver_not_found':
        return const IntercityBookingException(
            IntercityBookingErrorKind.driverNotFound, 'Ҳайдовчи профили топилмади');
      case 'already_booked_driver':
        return const IntercityBookingException(
            IntercityBookingErrorKind.alreadyBooked,
            'Сизда бу ҳайдовчига актив брон мавжуд');
      case 'already_active':
        return const IntercityBookingException(
            IntercityBookingErrorKind.alreadyActive, 'Сизда актив брон мавжуд');
      case 'phone_required':
        return const IntercityBookingException(
            IntercityBookingErrorKind.unknown, 'ic_ux_phone_required');
      case 'ride_not_accepting':
        return const IntercityBookingException(
            IntercityBookingErrorKind.unknown, 'ride_not_accepting');
      // Нарх серверда бошқача — жим равишда бошқа суммага ёзиб қўймаймиз.
      case 'price_changed':
        return const IntercityBookingException(
            IntercityBookingErrorKind.unknown, 'ic_ux_price_changed');
    }
    if (e.code == 'permission-denied' || e.code == 'unauthenticated') {
      return const IntercityBookingException(
        IntercityBookingErrorKind.permissionDenied,
        'booking_permission_denied',
      );
    }
    // Сервер ички матни фойдаланувчига кўрсатилмайди (CLAUDE.md §25) — логда.
    debugPrint('intercityCreateBooking failed: ${e.code} $detail');
    return const IntercityBookingException(
        IntercityBookingErrorKind.unknown, 'ic_ux_action_failed');
  }

  // ─── Мижознинг бронлари ─────────────────────────────────────────────

  /// Аудит M9 (2026-12-07): мижоз/ҳайдовчи бронлари сўрови чекланмаган эди — бош экран тинглагичи ([watchByUser])
  /// ҳар очилишда фойдаланувчининг БУТУН брон тарихини юкларди, клиентда эса 10 таси олинарди. Энди сервер тартиби
  /// (`createdAt desc`) ва `limit`. Индекс ҳали йўқ бўлса (`failed-precondition`) — аввалги чекланмаган сўровга
  /// қайтилади (экран бузилмайди; индекс deploy қилингач ўзи тежамли ишлайди).
  static Stream<List<IntercityBooking>> _orderedOrLegacy(
    Query<Map<String, dynamic>> ordered,
    Query<Map<String, dynamic>> legacy,
    List<IntercityBooking> Function(QuerySnapshot<Map<String, dynamic>> q) map,
    String tag,
  ) async* {
    try {
      // `await for` (yield* эмас): `yield*` оқим хатосини ушламасдан узатиб юборади.
      await for (final q in ordered.snapshots()) {
        yield map(q);
      }
    } on FirebaseException catch (e) {
      if (e.code != 'failed-precondition') rethrow;
      debugPrint('[IntercityBookings] $tag INTERCITY_BOOKINGS_INDEX_MISSING — чекланмаган сўровга қайтилди');
      yield* legacy.snapshots().map(map);
    }
  }

  /// Ҳайдовчи панели (бронлар ва хабарлар тарихи) — жонли БИРИНЧИ саҳифа шунча брон; эскилари йўқолмайди —
  /// [fetchOlderByDriver] (курсор билан «Яна кўрсатиш»). Индекс: `intercity_bookings (driverId ASC, createdAt DESC)`;
  /// тартиб `createdAt desc`, тенгликда ҳужжат ID desc.
  static const int driverBookingsLimit = 200;

  /// Бир неча телефон форматида ёзилган бўлиши мумкин — barchasini qamrab
  /// olamiz. `whereIn`'da 10 элементгача рухсат. Индекс: (userPhone ASC, createdAt DESC) — мавжуд.
  Stream<List<IntercityBooking>> watchByUser(
    String userPhone, {
    int limit = 10,
  }) {
    final aliases = phoneAliases(userPhone);
    if (aliases.isEmpty) return Stream.value(const []);
    final base = _bookings.where('userPhone', whereIn: aliases);
    return _orderedOrLegacy(
      base.orderBy('createdAt', descending: true).limit(limit),
      base,
      (q) {
        final list = q.docs.map(IntercityBooking.fromDoc).toList();
        list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        if (list.length > limit) return list.sublist(0, limit);
        return list;
      },
      'watchByUser',
    );
  }

  /// Yo'lovchining O'Z broni (bitta hujjat), real vaqt. Boshqa yo'lovchilar
  /// bronlariga tegmaydi: `intercity_bookings` ni faqat ishtirokchi (yo'lovchi
  /// yoki haydovchi) o'qiy oladi, `where driverId == X` ro'yxat so'rovi esa
  /// yo'lovchi uchun rad etiladi. Hujjat yo'q bo'lsa `null`.
  Stream<IntercityBooking?> watchMyBooking(String bookingId) {
    if (bookingId.isEmpty) return Stream.value(null);
    return _bookings
        .doc(bookingId)
        .snapshots()
        .map((s) => s.exists ? IntercityBooking.fromDoc(s) : null);
  }

  Future<IntercityBooking?> findActiveBookingForUser(
    String userPhone,
  ) async {
    final canonical = canonicalPhoneId(userPhone);
    if (canonical.isEmpty) return null;
    try {
      final snap = await _bookings
          .where('userPhone', isEqualTo: canonical)
          .where('status', whereIn: [
            IntercityBookingStatus.pending,
            IntercityBookingStatus.confirmed,
          ])
          .limit(5)
          .get();
      if (snap.docs.isEmpty) return null;
      final bookings = snap.docs.map(IntercityBooking.fromDoc).toList();
      bookings.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return bookings.first;
    } catch (e) {
      debugPrint('findActiveBookingForUser error: $e');
      return null;
    }
  }

  /// Bir martalik қидирув — UI старт пайтида тарихни тез олиш учун.
  Future<List<IntercityBooking>> recentByUser(
    String userPhone, {
    int limit = 10,
  }) async {
    final aliases = phoneAliases(userPhone);
    if (aliases.isEmpty) return const [];
    try {
      final base = _bookings.where('userPhone', whereIn: aliases);
      QuerySnapshot<Map<String, dynamic>> snap;
      try {
        snap = await base.orderBy('createdAt', descending: true).limit(limit).get();
      } on FirebaseException catch (e) {
        if (e.code != 'failed-precondition') rethrow;
        debugPrint('[IntercityBookings] recentByUser INTERCITY_BOOKINGS_INDEX_MISSING — чекланмаган сўровга қайтилди');
        snap = await base.get();
      }
      final list = snap.docs.map(IntercityBooking.fromDoc).toList();
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      if (list.length > limit) return list.sublist(0, limit);
      return list;
    } catch (_) {
      return const [];
    }
  }

  /// Сафар киноси — фақат ўз брони (confirmed/completed) бўлган йўловчи.
  Future<bool> userHasEntertainmentAccess({
    required String userPhone,
    required String driverId,
    String? bookingId,
  }) async {
    if (userPhone.trim().isEmpty || driverId.isEmpty) return false;

    bool statusOk(String status) =>
        status == IntercityBookingStatus.confirmed ||
        status == IntercityBookingStatus.completed;

    if (bookingId != null && bookingId.isNotEmpty) {
      try {
        final snap = await _bookings.doc(bookingId).get();
        if (!snap.exists) return false;
        final b = IntercityBooking.fromDoc(snap);
        if (!phonesMatch(b.userPhone, userPhone)) return false;
        if (b.driverId != driverId) return false;
        return statusOk(b.status);
      } catch (_) {
        return false;
      }
    }

    final list = await recentByUser(userPhone, limit: 20);
    return list.any(
      (b) => b.driverId == driverId && statusOk(b.status),
    );
  }

  // ─── Ишончли бронь яратиш ────────────────────────────────────────────

  /// Бронь яратиш — 2026-09-24 дан бошлаб **тўлиқ серверда**
  /// (`intercityCreateBooking` callable, Admin SDK). Илгари бу клиент
  /// транзакцияси эди, шунинг учун `intercity_drivers.seats` клиентга очиқ
  /// бўлиши керак эди — бу эса исталган клиентга исталган ҳайдовчининг
  /// ўринларини ёзиш имконини берарди (QA топилмаси #1). Энди Firestore
  /// Rules клиентга ҳам `seats` патчини, ҳам бронь `create`ни блоклайди.
  ///
  /// Сервер бажаради: ҳайдовчини ўқиш ва валидация (isActive, seats),
  /// seat камайтириш, бронь яратиш (status'ни **сервер** `autoAcceptBookings`
  /// бўйича белгилайди — клиент ўзини `confirmed` қила олмайди, топилма #2),
  /// қулфлар, мижоз aggregation ва хабарномалар.
  ///
  /// Қайтиш қиймати — янги бронь объекти (сервердан келган id/status билан).
  ///
  /// [idempotencyKey] — берилса шу калит юборилади (AI карточкаси `idemKey`и, эга 2026-12-15: қайта босиш ва
  /// `price_changed`дан кейинги қайта уриниш ўша калит билан); берилмаса — аввалгидек сонияли калит.
  Future<IntercityBooking> createBooking({
    required String driverId,
    required String driverPhone,
    required String driverName,
    required String carNumber,
    required String userPhone,
    required String userName,
    required String userGender,
    required String userBirthDate,
    required String fromCity,
    required String toCity,
    required String district,
    required int passengers,
    required int pricePerSeat,
    required DateTime departureTime,
    String? idempotencyKey,
  }) async {
    if (passengers < 1) {
      throw const IntercityBookingException(
          IntercityBookingErrorKind.unknown, 'ic_ux_passengers_invalid');
    }

    final userKey = canonicalPhoneId(userPhone);
    if (userKey.isEmpty || phoneDigits(userKey).length < 9) {
      throw const IntercityBookingException(
          IntercityBookingErrorKind.unknown, 'ic_ux_phone_required');
    }

    final totalAmount = passengers * pricePerSeat;
    if (totalAmount <= 0) {
      throw const IntercityBookingException(
        IntercityBookingErrorKind.unknown,
        'ride_not_accepting',
      );
    }

    final now = DateTime.now();
    final expiresAt = now.add(const Duration(minutes: 30));

    try {
      final res = await _functions
          .httpsCallable('intercityCreateBooking')
          .call<Map<String, dynamic>>({
        'driverId': driverId,
        'passengers': passengers,
        'pricePerSeat': pricePerSeat,
        'userName': userName,
        'userGender': userGender,
        'userBirthDate': userBirthDate,
        'fromCity': fromCity,
        'toCity': toCity,
        'district': district,
        'departureTimeMs': departureTime.millisecondsSinceEpoch,
        // Такрор босиш/тармоқ retry'ида дубль бронь бўлмаслиги учун.
        'idempotencyKey': idempotencyKey ??
            '${userKey}_${driverId}_${now.millisecondsSinceEpoch ~/ 1000}',
      });

      final data = Map<String, dynamic>.from(res.data);
      final bookingId = (data['bookingId'] as String?) ?? '';
      final status =
          (data['status'] as String?) ?? IntercityBookingStatus.pending;
      if (bookingId.isEmpty) {
        throw const IntercityBookingException(
            IntercityBookingErrorKind.unknown, 'ic_ux_action_failed');
      }

      return IntercityBooking(
        id: bookingId,
        userPhone: userPhone,
        userName: userName,
        driverId: driverId,
        driverPhone: driverPhone,
        driverName: driverName,
        carNumber: carNumber,
        fromCity: fromCity,
        toCity: toCity,
        district: district,
        passengers: passengers,
        pricePerSeat: pricePerSeat,
        totalAmount: totalAmount,
        status: status,
        createdAt: now,
        expiresAt: expiresAt,
        departureTime: departureTime,
        userGender: userGender,
        userBirthDate: userBirthDate,
        confirmedAt:
            status == IntercityBookingStatus.confirmed ? now : null,
      );
    } on FirebaseFunctionsException catch (e) {
      throw _mapFunctionsError(e);
    } on IntercityBookingException {
      rethrow;
    } catch (e) {
      final msg = e.toString();
      if (msg.contains('permission-denied')) {
        throw const IntercityBookingException(
          IntercityBookingErrorKind.permissionDenied,
          'booking_permission_denied',
        );
      }
      debugPrint('intercityCreateBooking failed: $e');
      throw const IntercityBookingException(
          IntercityBookingErrorKind.unknown, 'ic_ux_action_failed');
    }
  }

  // ─── Ҳайдовчи бронлари ───────────────────────────────────────────────

  Stream<List<IntercityBooking>> watchByDriver(
    String driverId, {
    bool includeArchived = false,
  }) {
    if (driverId.isEmpty) return Stream.value(const []);
    final base = _bookings.where('driverId', isEqualTo: driverId);
    return _orderedOrLegacy(
      base
          .orderBy('createdAt', descending: true)
          .orderBy(FieldPath.documentId, descending: true)
          .limit(driverBookingsLimit),
      base,
      (q) {
        var list = q.docs.map(IntercityBooking.fromDoc).toList();
        if (!includeArchived) {
          list = list.where((b) => !b.archivedByDriver).toList();
        }
        list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return list;
      },
      'watchByDriver',
    );
  }

  /// Ҳайдовчининг [afterBookingId] (ёки олдинги саҳифа [cursor]и) дан ЭСКИ бронлари — бир марталик ўқиш, [limit]
  /// тадан. Биринчи чақирувда курсор ҳужжати ID бўйича олинади (1 ўқиш) — `createdAt` нинг аниқ қиймати сақланади.
  /// Индекс йўқ бўлса (`failed-precondition`) жонли оқим аллақачон чекланмаган сўровга қайтган — ҳаммаси юкланган,
  /// шунинг учун бўш саҳифа ва `hasMore: false`.
  Future<IntercityBookingPage> fetchOlderByDriver(
    String driverId, {
    required String afterBookingId,
    DocumentSnapshot<Map<String, dynamic>>? cursor,
    int limit = driverBookingsLimit,
  }) async {
    if (driverId.isEmpty) return const IntercityBookingPage.empty();
    final after = cursor ?? await _bookings.doc(afterBookingId).get();
    if (!after.exists) return const IntercityBookingPage.empty();
    try {
      final snap = await _bookings
          .where('driverId', isEqualTo: driverId)
          .orderBy('createdAt', descending: true)
          .orderBy(FieldPath.documentId, descending: true)
          .startAfterDocument(after)
          .limit(limit)
          .get();
      return IntercityBookingPage(
        items: snap.docs.map(IntercityBooking.fromDoc).toList(growable: false),
        cursor: snap.docs.isEmpty ? after : snap.docs.last,
        hasMore: snap.docs.length >= limit,
      );
    } on FirebaseException catch (e) {
      if (e.code != 'failed-precondition') rethrow;
      debugPrint('[IntercityBookings] fetchOlderByDriver INTERCITY_BOOKINGS_INDEX_MISSING — жонли оқим тўлиқ');
      return const IntercityBookingPage.empty();
    }
  }

  /// Битта брон (бир марталик ўқиш); йўқ бўлса — `null`.
  Future<IntercityBooking?> fetchBooking(String bookingId) async {
    if (bookingId.isEmpty) return null;
    final s = await _bookings.doc(bookingId).get();
    return s.exists ? IntercityBooking.fromDoc(s) : null;
  }

  Stream<List<IntercityBooking>> watchPendingByDriver(String driverId) {
    if (driverId.isEmpty) return Stream.value(const []);
    return _bookings
        .where('driverId', isEqualTo: driverId)
        .where('status', isEqualTo: IntercityBookingStatus.pending)
        .snapshots()
        .map((q) {
      final list = q.docs.map(IntercityBooking.fromDoc).toList();
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    });
  }

  Future<void> acceptBooking({
    required String bookingId,
    required String driverId,
  }) async {
    final ref = _bookings.doc(bookingId);
    IntercityBooking? accepted;

    await _db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;
      final b = IntercityBooking.fromDoc(snap);
      if (b.driverId != driverId ||
          b.status != IntercityBookingStatus.pending) {
        return;
      }
      tx.update(ref, {
        'status': IntercityBookingStatus.confirmed,
        'confirmedAt': FieldValue.serverTimestamp(),
      });
      accepted = b;
    });

    final b = accepted;
    if (b == null || b.userPhone.isEmpty) return;
    await notifyPassengerAccepted(bookingId);
  }

  /// Йўловчига «ҳайдовчи қабул қилди» push'и — сервер callable орқали
  /// ([NotificationDelivery.write], эга 2026-12-06). Сервер брон ҳайдовчиси
  /// эканини текширади, матнни йўловчи тилида ўзи ёзади, такрорда иккинчи
  /// хабар ёзмайди. Аввал клиент `notifications` га ўзи ёзарди
  /// (`_writePassengerNotification`) — эски APK'лар учун rules'да торайтирилган
  /// ҳолда қолди.
  ///
  /// Брон аллақачон тасдиқланган: push хатоси қабулни бекор қилмайди ва
  /// ҳайдовчига хато кўрсатилмайди — фақат лог (23/24-банд).
  @visibleForTesting
  Future<void> notifyPassengerAccepted(String bookingId) async {
    try {
      await NotificationDelivery.write(
        functions: _functions,
        type: 'intercity_pickup_request',
        bookingId: bookingId,
      );
    } catch (e, st) {
      unawaited(CrashReport.nonFatal(
        e,
        st,
        reason: 'USER_NOTIFICATION_SEND_FAILED',
        keys: {
          'code': NotificationDelivery.errorCodeOf(e),
          'type': 'intercity_pickup_request',
        },
      ));
    }
  }

  Future<void> rejectBooking({
    required String bookingId,
    required String driverId,
    String? reason,
  }) async {
    final snap = await _bookings.doc(bookingId).get();
    if (!snap.exists) return;
    if (IntercityBooking.fromDoc(snap).driverId != driverId) return;
    await cancelBooking(
      bookingId: bookingId,
      reason: reason ?? 'Ҳайдовчи рад этди',
    );
  }

  /// Сафарни якунлаш — серверда (`intercityCompleteBooking`): статус,
  /// seat қайтариш (seatCapacity билан чекланган) ва йўловчига хабар.
  /// Seat мутацияси клиентда қолдирилмади — қаранг [createBooking] изоҳи.
  Future<void> completeBooking({
    required String bookingId,
    required String driverId,
  }) async {
    try {
      await _functions
          .httpsCallable('intercityCompleteBooking')
          .call<Map<String, dynamic>>({'bookingId': bookingId});
    } on FirebaseFunctionsException catch (e) {
      throw _mapFunctionsError(e);
    }
  }

  Future<void> markPickedUp(String bookingId) async {
    await _bookings.doc(bookingId).update({
      'pickedUp': true,
      'pickedUpAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> setArchived({
    required String bookingId,
    required bool archived,
  }) async {
    await _bookings.doc(bookingId).update({
      'archivedByDriver': archived,
    });
  }

  Future<void> updatePickup({
    required String bookingId,
    required String userPhone,
    String? address,
    double? lat,
    double? lng,
  }) async {
    final ref = _bookings.doc(bookingId);
    final snap = await ref.get();
    if (!snap.exists) return;
    final b = IntercityBooking.fromDoc(snap);
    if (canonicalPhoneId(b.userPhone) != canonicalPhoneId(userPhone)) return;
    await ref.update({
      if (address != null) 'pickupAddress': address.trim(),
      if (lat != null) 'pickupLat': lat,
      if (lng != null) 'pickupLng': lng,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<bool> getDriverAutoAccept(String driverId) async {
    if (driverId.isEmpty) return false;
    final snap = await _drivers.doc(driverId).get();
    return (snap.data()?['autoAcceptBookings'] as bool?) ?? false;
  }

  Future<void> setDriverAutoAccept(String driverId, bool value) async {
    if (driverId.isEmpty) return;
    final ref = _drivers.doc(driverId);
    final data = {
      'autoAcceptBookings': value,
      'updatedAt': FieldValue.serverTimestamp(),
    };
    final snap = await ref.get();
    if (snap.exists) {
      await ref.update(data);
    } else {
      await ref.set(data, SetOptions(merge: true));
    }
  }

  // ─── Бронни бекор қилиш ──────────────────────────────────────────────

  /// Ҳайдовчи рейсни ёпганда ёки янги рейс очганда — барча pending/confirmed бронлар.
  /// Xatolarni yutadi (yangi reys ochishda to'siq bo'lmasin) — natija: bekor
  /// qilinganlar soni. Xatoni ko'rsatish kerak bo'lsa
  /// [cancelActiveBookingsForDriverDetailed].
  Future<int> cancelActiveBookingsForDriver(
    String driverId, {
    String reason = 'Ҳайдовчи рейсни бекор қилди',
  }) async {
    try {
      return (await cancelActiveBookingsForDriverDetailed(driverId,
              reason: reason))
          .cancelled;
    } catch (_) {
      return 0;
    }
  }

  /// Yuqoridagining aniq natijali varianti: nechtasi bekor qilindi va nechtasi
  /// bekor qilinmadi. Ro'yxatni o'qish xatosi ISTISNO sifatida chiqadi
  /// (chaqiruvchi "hech narsa bekor qilinmadi" deb bilishi kerak).
  Future<({int cancelled, int failed})> cancelActiveBookingsForDriverDetailed(
    String driverId, {
    String reason = 'Ҳайдовчи рейсни бекор қилди',
  }) async {
    if (driverId.isEmpty) return (cancelled: 0, failed: 0);
    final snap = await _bookings
        .where('driverId', isEqualTo: driverId)
        .where('status', whereIn: [
          IntercityBookingStatus.pending,
          IntercityBookingStatus.confirmed,
        ])
        .get();
    var cancelled = 0;
    var failed = 0;
    for (final doc in snap.docs) {
      try {
        await cancelBooking(bookingId: doc.id, reason: reason);
        cancelled++;
      } catch (_) {
        failed++;
      }
    }
    return (cancelled: cancelled, failed: failed);
  }

  /// Мижоз ёки ҳайдовчи бекор қилади.
  ///
  ///
  /// 2026-09-24: бекор қилиш ҳам **серверда** (`intercityCancelBooking`):
  /// статус, seat қайтариш (seatCapacity билан чекланган), мижоз
  /// aggregation, қулф тозалаш ва хабарномалар (йўловчига, йўловчи ўзи
  /// бекор қилса — ҳайдовчига ҳам). Рухсат серверда текширилади: фақат
  /// иштирокчи (йўловчи/ҳайдовчи) ёки админ. Қаранг [createBooking] изоҳи.
  Future<void> cancelBooking({
    required String bookingId,
    String? reason,
  }) async {
    try {
      await _functions
          .httpsCallable('intercityCancelBooking')
          .call<Map<String, dynamic>>({
        'bookingId': bookingId,
        'reason': reason ?? '',
      });
    } on FirebaseFunctionsException catch (e) {
      throw _mapFunctionsError(e);
    } catch (_) {
      throw const IntercityBookingException(
          IntercityBookingErrorKind.unknown, 'booking_cancel_failed');
    }
  }
}

/// [IntercityBookingsRepository.fetchOlderByDriver] саҳифаси.
class IntercityBookingPage {
  const IntercityBookingPage({required this.items, required this.cursor, required this.hasMore});
  const IntercityBookingPage.empty()
      : items = const [],
        cursor = null,
        hasMore = false;

  final List<IntercityBooking> items;

  /// Кейинги саҳифа учун (охирги ҳужжат).
  final DocumentSnapshot<Map<String, dynamic>>? cursor;
  final bool hasMore;
}