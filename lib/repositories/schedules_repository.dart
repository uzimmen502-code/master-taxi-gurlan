import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../core/service_config_holder.dart';
import '../core/utils/formatters.dart';
import 'driver_repository.dart';
import 'intercity_bookings_repository.dart';
import 'queue_daily_counters.dart';
import 'ride_age_repository.dart';
import '../models/schedule.dart';
import '../utils/intercity_places.dart';

class DriverScheduleApprovalException implements Exception {
  const DriverScheduleApprovalException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// `schedules` collection — marshrut taksi haydovchilarining kunlik reyslari.
class SchedulesRepository {
  SchedulesRepository({FirebaseFirestore? db})
      : _db = db ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _col =>
      _db.collection('schedules');

  Future<Schedule?> getById(String id) async {
    if (id.isEmpty) return null;
    final snap = await _col.doc(id).get();
    if (!snap.exists) return null;
    return Schedule.fromDoc(snap);
  }

  /// Real-time `seatsLeft` — haydovchi paneli учун единствен манба.
  Stream<Schedule?> watchById(String id) {
    if (id.isEmpty) return Stream.value(null);
    return _col.doc(id).snapshots().map((snap) {
      if (!snap.exists) return null;
      return Schedule.fromDoc(snap);
    });
  }

  /// Bugungi sanaga belgilangan, aktiv marshrut reyslarini qaytaradi.
  /// Filtirlash (yo'nalish, masofa, expired) chaqiruvchi tarafda — bu yerda
  /// faqat raw Firestore so'rovi.
  Future<List<Schedule>> searchActiveToday({
    required String date,
    String taxiType = 'marshrut',
  }) async {
    final snap = await _col
        .where('taxiType', isEqualTo: taxiType)
        .where('date', isEqualTo: date)
        .where('isActive', isEqualTo: true)
        .get();
    return snap.docs.map(Schedule.fromDoc).toList(growable: false);
  }

  /// Bugungi haydovchi aktiv reysi (bo'lsa).
  Future<Schedule?> getTodayActiveForDriver({
    required String driverId,
    required String date,
    String taxiType = 'marshrut',
  }) async {
    if (driverId.isEmpty) return null;
    final snap = await _col
        .where('driverId', isEqualTo: driverId)
        .where('taxiType', isEqualTo: taxiType)
        .where('date', isEqualTo: date)
        .where('isActive', isEqualTo: true)
        .limit(1)
        .get();
    if (snap.docs.isEmpty) return null;
    return Schedule.fromDoc(snap.docs.first);
  }

  /// `taxiType` фильтрисиз — har қайси таxi турдаги aktiv reys.
  /// Driver home screen учун — у йерда бугунги ҳар қандай аctiv reys текширилади.
  Future<Schedule?> getTodayActiveForDriverAnyType({
    required String driverId,
    required String date,
  }) async {
    if (driverId.isEmpty) return null;
    final snap = await _col
        .where('driverId', isEqualTo: driverId)
        .where('date', isEqualTo: date)
        .where('isActive', isEqualTo: true)
        .limit(1)
        .get();
    if (snap.docs.isEmpty) return null;
    return Schedule.fromDoc(snap.docs.first);
  }

  /// Бугунги ҳайдовчининг aktiv reys'и бор-йўқлиги (тeзкор тeкширув).
  Future<bool> hasActiveToday({
    required String driverId,
    required String date,
  }) async {
    if (driverId.isEmpty) return false;
    final snap = await _col
        .where('driverId', isEqualTo: driverId)
        .where('date', isEqualTo: date)
        .where('isActive', isEqualTo: true)
        .limit(1)
        .get();
    return snap.docs.isNotEmpty;
  }

  /// Муддати ўтган aktiv reys'ларни ёпиш. Ҳеч бўлмаса биттаси
  /// ёпилган бўлса `true` қайтаради.
  Future<bool> closeExpiredForDriver(String driverId) async {
    if (driverId.isEmpty) return false;
    final canonId = canonicalPhoneId(driverId);
    try {
      final now = Timestamp.now();
      final snap = await _col
          .where('driverId', isEqualTo: canonId)
          .where('isActive', isEqualTo: true)
          .get();
      final batch = _db.batch();
      bool hasExpired = false;
      var deactivateIntercity = false;
      for (final doc in snap.docs) {
        final exp = doc.data()['expiresAt'] as Timestamp?;
        if (exp != null && exp.compareTo(now) < 0) {
          batch.update(doc.reference, {'isActive': false});
          hasExpired = true;
          if ((doc.data()['taxiType'] as String?) == 'intercity') {
            deactivateIntercity = true;
          }
        }
      }
      if (deactivateIntercity) {
        batch.update(_db.collection('intercity_drivers').doc(canonId), {
          'isActive': false,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      if (hasExpired) await batch.commit();
      return hasExpired;
    } catch (_) {
      return false;
    }
  }

  /// Иш кунини якунлаш — бугунги барча aktiv reys'ларни ёпиш.
  /// Muvaffaqiyatli bo'lsa true; xato bo'lsa false (chaqiruvchi ko'rsata oladi).
  Future<bool> endTodayWork({
    required String driverId,
    required String date,
  }) async {
    if (driverId.isEmpty) return true;
    final canonId = canonicalPhoneId(driverId);
    try {
      final snap = await _col
          .where('driverId', isEqualTo: canonId)
          .where('date', isEqualTo: date)
          .where('isActive', isEqualTo: true)
          .get();
      final batch = _db.batch();
      var hadIntercity = false;
      for (final doc in snap.docs) {
        batch.update(doc.reference, {'isActive': false});
        if ((doc.data()['taxiType'] as String?) == 'intercity') {
          hadIntercity = true;
        }
      }
      if (hadIntercity) {
        batch.update(_db.collection('intercity_drivers').doc(canonId), {
          'isActive': false,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Бугунги aktiv reys'дa `seatsLeft` ни 1 ўзгартириш (қўшимча йўловчи).
  Future<int?> adjustSeatsToday({
    required String driverId,
    required String date,
    required int delta,
  }) async {
    if (driverId.isEmpty) return null;
    try {
      final snap = await _col
          .where('driverId', isEqualTo: driverId)
          .where('date', isEqualTo: date)
          .where('isActive', isEqualTo: true)
          .limit(1)
          .get();
      if (snap.docs.isEmpty) return null;
      final current = (snap.docs.first.data()['seatsLeft'] ?? 0) as int;
      if (delta < 0 && current <= 0) return current;
      await snap.docs.first.reference.update({
        'seatsLeft': FieldValue.increment(delta),
      });
      return current + delta;
    } catch (_) {
      return null;
    }
  }

  /// O'rin yoki yo'nalishni yangilash.
  Future<void> updateSeatsAndDirection({
    required String scheduleId,
    required int seatsLeft,
    String? direction,
  }) async {
    if (scheduleId.isEmpty) return;
    await _col.doc(scheduleId).update({
      'seatsLeft': seatsLeft,
      if (direction != null) 'direction': direction,
    });
  }

  /// Haydovchining bugungi reysini ro'yxatdan o'tkazish (marshrut / alone /
  /// intercity uchun universal).
  ///
  /// Atomic flow:
  ///   1. Bugungi (driverId + taxiType + date) aktiv reyslar `isActive=false`.
  ///   2. Yangi `schedules/{auto}` document.
  ///   3. `queue/{driverId}` set (haydovchi навбатга турадi).
  ///   4. `drivers/{driverId}` update (`isAvailable=true`, todayFrom/To, seats).
  ///
  /// Marshrut uchun [stops] va [direction] talab qilinadi; alone uchun
  /// [startTime]/[endTime]; intercity uchun [price].
  Future<String> registerDriverSchedule({
    required String driverId,
    required String taxiType,
    required String driverName,
    required String driverPhone,
    required String driverCar,
    required String driverPlate,
    required String date,
    required DateTime expiresAt,
    required int seats,
    required String fromText,
    required String toText,
    List<String> stops = const [],
    String direction = '',
    String? startTime,
    String? endTime,
    int? price,
    /// Taxi billing (D-TAXI-13): `publishTaxiTrip` берган `taxi_trips` id.
    /// Эълон фақат тўловдан КЕЙИН рўйхатга тушади — id шу ерда
    /// `intercity_drivers.billingTripId` га ёзилади, бекор/тугатишда
    /// шу id билан сервер чақирилади.
    String? billingTripId,
  }) async {
    if (taxiType == 'marshrut') {
      throw UnsupportedError(
        'Marshrut uchun MarshrutDriverRepository.register ishlating',
      );
    }
    final canonId = canonicalPhoneId(driverId);
    final driverRef = _db.collection('drivers').doc(canonId);
    final driverSnap = await driverRef.get();
    final driverData = driverSnap.data() ?? const <String, dynamic>{};
    // #13 — admin `drivers.car` манбаи
    final resolvedCar = driverCar.trim().isNotEmpty
        ? driverCar.trim()
        : ((driverData['car'] ?? '') as String).trim();
    final resolvedPlate = driverPlate.trim().isNotEmpty
        ? driverPlate.trim()
        : ((driverData['plate'] ?? '') as String).trim();
    // R-7: ҳуқуқ — capability (`starter`/`verified`…), `drivers.approved` эмас.
    // Қоида ҳам шуни текширади; бу ерда фақат тушунарли хабар учун.
    final allowed = await DriverRepository(db: _db)
        .isApprovedForTaxi(uid: canonId, taxiType: taxiType);
    if (!allowed) {
      throw const DriverScheduleApprovalException(
        'Такси хизмати ҳали ёқилмаган ёки янги рейс учун текширув керак',
      );
    }

    final fromNormalized = taxiType == 'intercity'
        ? IntercityPlaces.normalizeLocation(fromText.trim())
        : fromText.trim();
    final toNormalized = taxiType == 'intercity'
        ? IntercityPlaces.normalizeLocation(toText.trim())
        : toText.trim();
    final stopsNormalized = taxiType == 'intercity'
        ? stops
            .map((s) => IntercityPlaces.normalizeLocation(s))
            .toList(growable: false)
        : stops;

    final oldSnap = await _col
        .where('driverId', isEqualTo: canonId)
        .where('taxiType', isEqualTo: taxiType)
        .where('date', isEqualTo: date)
        .where('isActive', isEqualTo: true)
        .get();

    // Эга 2026-12-15 («тузат»): навбат ҳужжати бутунлай қайта ёзилади — ШУ
    // Тошкент кунида кунлик ҳисоблагичлар (todayTrips/Rejects/Timeouts) 0
    // бўлиб қолмасин (аввал майдонлар ўчиб кетарди): мавжудлари кўчади,
    // янги кунда — 0. Қоида ва сервер нусхаси — [QueueDailyCounters].
    final daily = await QueueDailyCounters.readForRegistration(_db, canonId);

    final batch = _db.batch();
    for (final d in oldSnap.docs) {
      batch.update(d.reference, {'isActive': false});
    }

    final schedRef = _col.doc();
    final scheduleData = <String, dynamic>{
      'driverId': canonId,
      'driverName': driverName,
      'driverPhone': driverPhone,
      'car': resolvedCar,
      'plate': resolvedPlate,
      'taxiType': taxiType,
      'date': date,
      'from': fromNormalized,
      'to': toNormalized,
      'stops': stopsNormalized,
      'direction': direction,
      'seats': seats,
      'seatsLeft': seats,
      'isActive': true,
      'expiresAt': Timestamp.fromDate(expiresAt),
      'createdAt': FieldValue.serverTimestamp(),
    };
    if (startTime != null) scheduleData['startTime'] = startTime;
    if (endTime != null) scheduleData['endTime'] = endTime;
    if (price != null) scheduleData['price'] = price;
    batch.set(schedRef, scheduleData);

    final queueRef = _db.collection('queue').doc(canonId);
    batch.set(queueRef, {
      'driverId': canonId,
      'driverName': driverName,
      'driverPhone': driverPhone,
      'car': resolvedCar,
      'plate': resolvedPlate,
      'taxiType': taxiType,
      'from': fromNormalized,
      'to': toNormalized,
      'stops': stopsNormalized,
      'scheduleId': schedRef.id,
      'seats': seats,
      'seatsLeft': seats,
      'date': date,
      'onlineAt': FieldValue.serverTimestamp(),
      'isActive': true,
      'expiresAt': Timestamp.fromDate(expiresAt),
      ...daily.counters.toMap(),
    });

    batch.set(
        driverRef,
        {
          'isAvailable': true,
          'todayFrom': fromNormalized,
          'todayTo': toNormalized,
          'seatsLeft': seats,
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true));

    // intercity haydovchilar uchun intercity_drivers kolleksiyasiga sync
    if (taxiType == 'intercity') {
      // Avvalgi reysdan qolgan pending/confirmed bronlar — yangi reysga o'tmasin.
      await IntercityBookingsRepository(db: _db).cancelActiveBookingsForDriver(
        canonId,
        reason: 'Ҳайдовчи янги рейс очди — аввалги бронлар бекор',
      );

      final intercityRef = _db.collection('intercity_drivers').doc(canonId);
      final phoneKey = canonicalPhoneId(driverPhone);

      // #11 — бир телефонда бир нечта актив рейс бўлмасин
      if (phoneKey.length >= 9) {
        final dupActive = await _db
            .collection('intercity_drivers')
            .where('phoneDigits', isEqualTo: phoneKey)
            .where('isActive', isEqualTo: true)
            .get();
        for (final d in dupActive.docs) {
          batch.update(d.reference, {
            'isActive': false,
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
      }

      int hour = 8;
      int minute = 0;
      if (startTime != null && startTime.contains(':')) {
        final parts = startTime.split(':');
        hour = int.tryParse(parts[0]) ?? 8;
        minute = int.tryParse(parts[1]) ?? 0;
      }
      batch.set(
          intercityRef,
          {
            'name': driverName,
            'phone': driverPhone,
            'phoneDigits': phoneKey,
            'car': resolvedCar,
            'plate': resolvedPlate,
            'seatCapacity': seats,
            'seats': seats,
            'price': price ?? 0,
            'hour': hour,
            'minute': minute,
            'scheduleDate': date,
            'isActive': true,
            'isOnPanel': true,
            if (billingTripId != null && billingTripId.isNotEmpty)
              'billingTripId': billingTripId,
            'rating': 4.5,
            'from': fromNormalized,
            'to': toNormalized,
            'stops': stopsNormalized,
            'routeLabel': stopsNormalized.isNotEmpty
                ? stopsNormalized.join(' → ')
                : '$fromNormalized → $toNormalized',
            // Ҳудуд муҳри — бош саҳифадаги 4-бўлим «шу тумандан
            // чиқаётган рейслар» ни шу майдон бўйича сўрайди.
            ...ServiceConfigHolder.reportStamp(),
            'updatedAt': FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true));
    }

    await batch.commit();
    if (taxiType == 'intercity') {
      // Ёш оралиғи (эга 2026-12-19): эълондан КЕЙИН алоҳида best-effort ёзув (розилик бўлса оралиқ,
      // бўлмаса ўчади) — эълон ҳеч қачон шу сабабли йиқилмайди ва секинлашмайди.
      unawaited(RideAgeRepository(db: _db).syncDriverRide(canonId).catchError((Object e) {
        debugPrint('[Schedules] RIDE_AGE_SYNC_FAILED: $e');
      }));
    }
    return schedRef.id;
  }
}
