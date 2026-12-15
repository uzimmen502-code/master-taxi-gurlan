import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/utils/formatters.dart';
import '../models/oil_vehicle.dart';
import '../repositories/user_repository.dart';

/// Moy almashtirish — mashina, tarix, punkt, bron.
class OilChangeRepository {
  OilChangeRepository({
    FirebaseFirestore? db,
    UserRepository? userRepo,
  })  : _db = db ?? FirebaseFirestore.instance,
        _userRepo = userRepo ?? UserRepository();

  final FirebaseFirestore _db;
  final UserRepository _userRepo;

  CollectionReference<Map<String, dynamic>> _vehicles(String uid) =>
      _db.collection('users').doc(canonicalPhoneId(uid)).collection('vehicles');

  CollectionReference<Map<String, dynamic>> _history(
    String uid,
    String vehicleId,
  ) =>
      _vehicles(uid).doc(vehicleId).collection('oil_history');

  Stream<List<OilVehicle>> watchVehicles(String uid) {
    final id = canonicalPhoneId(uid);
    if (id.length < 9) return Stream.value(const []);
    return _vehicles(id).snapshots().map((s) {
      final list = s.docs.map(OilVehicle.fromDoc).toList();
      list.sort((a, b) {
        if (a.isPrimary != b.isPrimary) return a.isPrimary ? -1 : 1;
        return (a.createdAt ?? DateTime(2000))
            .compareTo(b.createdAt ?? DateTime(2000));
      });
      return list;
    });
  }

  Future<List<OilVehicle>> listVehicles(String uid) async {
    final id = canonicalPhoneId(uid);
    if (id.length < 9) return const [];
    final snap = await _vehicles(id).get();
    final list = snap.docs.map(OilVehicle.fromDoc).toList();
    list.sort((a, b) {
      if (a.isPrimary != b.isPrimary) return a.isPrimary ? -1 : 1;
      return (a.createdAt ?? DateTime(2000))
          .compareTo(b.createdAt ?? DateTime(2000));
    });
    return list;
  }

  /// Profil avtomobilidan birlamchi mashina yaratadi (yo‘q bo‘lsa).
  Future<OilVehicle?> ensureFromProfile(String uid) async {
    final id = canonicalPhoneId(uid);
    if (id.length < 9) return null;

    final existing = await listVehicles(id);
    if (existing.isNotEmpty) {
      return existing.firstWhere((v) => v.isPrimary, orElse: () => existing.first);
    }

    final car = await _userRepo.getCarInfo(id);
    if (car == null) return null;
    final model = (car['carModel'] ?? '').trim();
    final color = (car['carColor'] ?? '').trim();
    final plate = (car['carPlate'] ?? '').trim();
    final seats = int.tryParse(car['carSeats'] ?? '') ?? 0;
    final brand = (car['carBrand'] ?? '').trim();
    final year = int.tryParse(car['carYear'] ?? '') ?? 0;
    final engine = (car['carEngine'] ?? '').trim();
    final fuelType = (car['carFuelType'] ?? '').trim();
    final usageTags = (car['carUsageTags'] ?? '')
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (model.isEmpty && plate.isEmpty && brand.isEmpty) return null;

    final gasOrTaxi = fuelType == 'cng' ||
        fuelType == 'lpg' ||
        usageTags.contains('taxi');
    final ref = _vehicles(id).doc();
    final vehicle = OilVehicle(
      id: ref.id,
      brand: brand,
      model: model.isNotEmpty ? model : brand,
      color: color,
      plate: plate,
      year: year,
      engine: engine,
      fuelType: fuelType,
      usageTags: usageTags,
      seats: seats > 0 ? seats : 4,
      intervalKm: gasOrTaxi ? 7000 : 10000,
      isPrimary: true,
    );
    await ref.set(vehicle.toMap(forCreate: true));
    return vehicle.copyWith(id: ref.id);
  }

  Future<String> saveVehicle({
    required String uid,
    required OilVehicle vehicle,
    bool syncProfile = true,
  }) async {
    final id = canonicalPhoneId(uid);
    final col = _vehicles(id);
    final isNew = vehicle.id.isEmpty;
    final ref = isNew ? col.doc() : col.doc(vehicle.id);

    if (vehicle.isPrimary) {
      final all = await col.get();
      final batch = _db.batch();
      for (final d in all.docs) {
        if (d.id == ref.id) continue;
        if (d.data()['isPrimary'] == true) {
          batch.update(d.reference, {'isPrimary': false});
        }
      }
      batch.set(
        ref,
        vehicle.copyWith(id: ref.id, isPrimary: true).toMap(forCreate: isNew),
        SetOptions(merge: true),
      );
      await batch.commit();
    } else {
      await ref.set(
        vehicle.copyWith(id: ref.id).toMap(forCreate: isNew),
        SetOptions(merge: true),
      );
    }

    if (syncProfile && vehicle.isPrimary) {
      await _userRepo.saveCarInfo(
        uid: id,
        carModel: vehicle.model,
        carColor: vehicle.color,
        carPlate: vehicle.plate,
        carSeats: vehicle.seats > 0 ? vehicle.seats : 4,
        carBrand: vehicle.brand,
        carYear: vehicle.year,
        carEngine: vehicle.engine,
        carFuelType: vehicle.fuelType,
        carUsageTags: vehicle.usageTags,
      );
    }
    return ref.id;
  }

  Future<void> recordOilChange({
    required String uid,
    required String vehicleId,
    required DateTime changedAt,
    required int odometerKm,
    required String oilType,
    String serviceName = '',
    String note = '',
    int intervalKm = 5000,
    int intervalMonths = 6,
  }) async {
    final id = canonicalPhoneId(uid);
    final vRef = _vehicles(id).doc(vehicleId);
    final hRef = _history(id, vehicleId).doc();
    final batch = _db.batch();
    batch.set(hRef, {
      'changedAt': Timestamp.fromDate(changedAt),
      'odometerKm': odometerKm,
      'oilType': oilType.trim(),
      'serviceName': serviceName.trim(),
      'note': note.trim(),
      'createdAt': FieldValue.serverTimestamp(),
    });
    batch.set(
      vRef,
      {
        'oilType': oilType.trim(),
        'lastChangedAt': Timestamp.fromDate(changedAt),
        'lastOdometerKm': odometerKm,
        'currentOdometerKm': odometerKm,
        'intervalKm': intervalKm,
        'intervalMonths': intervalMonths,
        'updatedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
    await batch.commit();
  }

  Stream<List<OilHistoryEntry>> watchHistory(String uid, String vehicleId) {
    final id = canonicalPhoneId(uid);
    return _history(id, vehicleId)
        .orderBy('changedAt', descending: true)
        .snapshots()
        .map((s) => s.docs.map(OilHistoryEntry.fromDoc).toList());
  }

  Stream<List<OilServicePoint>> watchServicePoints() {
    return _db
        .collection('oil_change_services')
        .where('active', isEqualTo: true)
        .snapshots()
        .map((s) => s.docs.map(OilServicePoint.fromDoc).toList());
  }

  /// Туманнинг AVA Сервис маркази (фаол бўлса). Битта ҳужжат ўқиш, индекс шарт эмас.
  Future<OilServicePoint?> fetchAvaCenter(String districtId) async {
    if (districtId.trim().isEmpty) return null;
    try {
      final snap = await _db.collection('oil_change_services').doc(OilServicePoint.avaCenterId(districtId)).get();
      if (!snap.exists) return null;
      final p = OilServicePoint.fromDoc(snap);
      return p.active && p.isAvaCenter ? p : null;
    } catch (_) {
      return null;
    }
  }

  /// Админ: барча AVA марказлари (фаол ва ўчиқ).
  Stream<List<OilServicePoint>> watchAvaCenters() {
    return _db
        .collection('oil_change_services')
        .where('isAvaCenter', isEqualTo: true)
        .snapshots()
        .map((s) => s.docs.map(OilServicePoint.fromDoc).toList());
  }

  /// Админ: туман марказини сақлаш (rules: `oil_change_services` write = isAdmin). ID туманга боғлиқ —
  /// қайта сақлаш дубликат яратмайди. [actor] — админ тахаллуси `adm_…` (эга 2026-12-15; телефон эмас), бўш бўлса
  /// `updatedBy` ёзилмайди.
  Future<void> saveAvaCenter(OilServicePoint p, {required String actor}) {
    final id = OilServicePoint.avaCenterId(p.districtId);
    return _db.collection('oil_change_services').doc(id).set({
      ...p.toMap(),
      'isAvaCenter': true,
      'updatedAt': FieldValue.serverTimestamp(),
      if (actor.isNotEmpty) 'updatedBy': actor,
    }, SetOptions(merge: true));
  }

  Future<List<OilPricePackage>> loadPricePackages() async {
    try {
      final snap =
          await _db.collection('settings').doc('oil_change').get();
      if (!snap.exists) return OilPricePackage.defaults;
      final raw = snap.data()?['packages'];
      if (raw is! List || raw.isEmpty) return OilPricePackage.defaults;
      final list = <OilPricePackage>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final m = Map<String, dynamic>.from(item);
        list.add(OilPricePackage(
          id: (m['id'] as String?) ?? 'pkg_${list.length}',
          name: (m['name'] as String?) ?? '',
          description: (m['description'] as String?) ?? '',
          priceFrom: (m['priceFrom'] as num?)?.toInt() ?? 0,
        ));
      }
      return list.isEmpty ? OilPricePackage.defaults : list;
    } catch (_) {
      return OilPricePackage.defaults;
    }
  }

  Future<String> createBooking({
    required String uid,
    required OilVehicle vehicle,
    required OilPricePackage package,
    required OilServicePoint point,
    required DateTime slotAt,
    required String phone,
    required String name,
  }) async {
    final id = canonicalPhoneId(uid);
    final ref = _db.collection('oil_change_bookings').doc();
    await ref.set({
      'uid': id,
      'vehicleId': vehicle.id,
      'vehicleLabel': vehicle.displayTitle,
      'packageId': package.id,
      'packageName': package.name,
      'servicePointId': point.id,
      'serviceName': point.name,
      'slotAt': Timestamp.fromDate(slotAt),
      'status': 'new',
      'priceFrom': package.priceFrom,
      'phone': phoneDigits(phone),
      'name': name.trim(),
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    return ref.id;
  }

  /// Бронни бекор қилиш мумкинми (эга 2026-12-03): фақат `new` — сервис ҳали қабул қилмаган (account_deletion
  /// `ACTIVE.oilBooking` билан бир хил). Rules эгага `status: cancelled` ёзишга рухсат беради.
  static bool canCancel(OilBooking b) => b.status == 'new';

  /// Эга ўз бронини бекор қилади — rules: ФАҚАТ `status` + `updatedAt`, қиймат `cancelled`.
  Future<void> cancelBooking(String bookingId) async {
    if (bookingId.isEmpty) return;
    await _db.collection('oil_change_bookings').doc(bookingId).update({
      'status': 'cancelled',
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  Stream<List<OilBooking>> watchMyBookings(String uid) {
    final id = canonicalPhoneId(uid);
    return _db
        .collection('oil_change_bookings')
        .where('uid', isEqualTo: id)
        .limit(20)
        .snapshots()
        .map((s) {
      final list = s.docs.map(OilBooking.fromDoc).toList();
      list.sort((a, b) => (b.createdAt ?? DateTime(2000))
          .compareTo(a.createdAt ?? DateTime(2000)));
      return list;
    });
  }
}
