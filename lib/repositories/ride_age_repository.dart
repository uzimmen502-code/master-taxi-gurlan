import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/utils/ride_age.dart';

/// Ҳайдовчи рейс ҳужжатидаги `driverAge` га нима ёзилади (соф, тест учун).
///
/// [current] — ҳужжатдаги ҳозирги хом қиймат (йўқ бўлса `null`), [desired] — туғилган санадан чиққан ёш.
/// `write == false` — ўзгариш йўқ (такрор чақирув ёзмайди). `write && value == null` — майдон ўчирилади.
({bool write, int? value}) driverAgeWrite({required Object? current, required int? desired}) {
  if (desired != null) return (write: current != desired, value: desired);
  return (write: current != null, value: null);
}

/// Шаҳарлараро аниқ ёш — ҳайдовчининг ЎЗ рейсидаги `driverAge` (эга 2026-12-19, розиликсиз).
/// Йўловчилар ёши (`passengerAges`) — фақат сервер.
///
/// Rules: `driverAge` — фақат эгаси, 18..99 бутун сон ёки ўчириш. Ёзув ҳеч қачон эълонни тўхтатмаслиги
/// керак — чақирувчи хатони ютади (best-effort).
class RideAgeRepository {
  RideAgeRepository({FirebaseFirestore? db}) : _dbOverride = db;

  final FirebaseFirestore? _dbOverride;
  FirebaseFirestore get _db => _dbOverride ?? FirebaseFirestore.instance;

  /// Ҳайдовчининг ўз рейс ҳужжатини (`intercity_drivers/{uid}`) `users/{uid}.birthDate` га мослайди:
  /// ёш 18..99 — қиймат, сана йўқ/нотўғри/18 дан кичик — майдон ўчади. Рейс ҳужжати йўқ ёки ўзгариш йўқ —
  /// ёзилмайди. Фақат `driverAge` ёзилади (`updatedAt` ҳам эмас — бошқа мантиққа таъсир қилмасин).
  /// Транзакция (22-банд): `users` ёки рейс ҳужжати шу пайт ўзгарса — эскирган маълумот билан ёзмайди.
  Future<void> syncDriverRide(String uid, {DateTime? now}) async {
    if (uid.isEmpty) return;
    final userRef = _db.collection('users').doc(uid);
    final rideRef = _db.collection('intercity_drivers').doc(uid);
    await _db.runTransaction<void>((tx) async {
      final user = await tx.get(userRef);
      final ride = await tx.get(rideRef);
      if (!ride.exists) return;
      final birthDate = ((user.data() ?? const <String, dynamic>{})['birthDate'] ?? '').toString();
      final desired = user.exists ? RideAge.fromBirthDate(birthDate, now: now) : null;
      final w = driverAgeWrite(current: ride.data()?['driverAge'], desired: desired);
      if (!w.write) return;
      tx.update(rideRef, {'driverAge': w.value ?? FieldValue.delete()});
    });
  }
}
