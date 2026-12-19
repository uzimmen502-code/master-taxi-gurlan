import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/utils/ride_age_range.dart';

/// Ҳайдовчи рейс ҳужжатидаги `driverAgeRange` га нима ёзилади (соф, тест учун).
///
/// [current] — ҳужжатдаги ҳозирги хом қиймат (йўқ бўлса `null`), [desired] — розилик ва санадан чиққан оралиқ.
/// `write == false` — ўзгариш йўқ (такрор чақирув ёзмайди). `write && value == null` — майдон ўчирилади.
({bool write, String? value}) driverAgeRangeWrite({required Object? current, required String? desired}) {
  if (desired != null) return (write: current != desired, value: desired);
  return (write: current != null, value: null);
}

/// Шаҳарлараро ёш оралиғи — розилик (`users/{uid}.showAgeRange`) ва ҳайдовчининг ЎЗ рейсидаги
/// `driverAgeRange` (эга 2026-12-19). Йўловчилар йиғиндиси (`passengerAgeRanges`) — фақат сервер.
///
/// Rules: `showAgeRange` — фақат эгаси, bool; `driverAgeRange` — эгаси, рўйхатдаги қиймат фақат розилик
/// билан, ўчириш доим. Шу синфдаги ёзувлар ҳеч қачон бронь/эълонни тўхтатмаслиги керак — чақирувчилар
/// хатони ютади (best-effort).
class RideAgeRepository {
  RideAgeRepository({FirebaseFirestore? db}) : _dbOverride = db;

  final FirebaseFirestore? _dbOverride;
  FirebaseFirestore get _db => _dbOverride ?? FirebaseFirestore.instance;

  /// Қурилмадаги жавоб кеши (ҳар фойдаланувчига алоҳида): `yes` | `no` | `dismissed`.
  static String prefsKey(String uid) => 'ride_age_consent_$uid';

  /// `users/{uid}` дан розилик (хом: `true`/`false`/йўқ) ва туғилган сана. Ҳужжат йўқ — `null`.
  Future<({Object? consent, String birthDate})?> loadProfile(String uid) async {
    final snap = await _db.collection('users').doc(uid).get();
    if (!snap.exists) return null;
    final d = snap.data() ?? const <String, dynamic>{};
    return (consent: d[RideAgeRange.consentField], birthDate: (d['birthDate'] ?? '').toString());
  }

  Future<void> saveConsent(String uid, bool on) => _db
      .collection('users')
      .doc(uid)
      .set({RideAgeRange.consentField: on}, SetOptions(merge: true));

  /// Ҳайдовчининг ўз рейс ҳужжатини (`intercity_drivers/{uid}`) розилик/санага мослайди: розилик ва
  /// оралиқ бор — қиймат, йўқ — майдон ўчади. Рейс ҳужжати йўқ ёки ўзгариш йўқ — ёзилмайди.
  /// Фақат `driverAgeRange` ёзилади (`updatedAt` ҳам эмас — бошқа мантиққа таъсир қилмасин).
  ///
  /// Транзакция (22-банд): эълондан кейинги синхрон ва розилик варағидан кейинги синхрон бир вақтда
  /// ишласа, эскирган розилик билан янги қийматни ўчириб юбормасин — `users` ҳужжати ўзгарса қайта уринади.
  Future<void> syncDriverRide(String uid, {DateTime? now}) async {
    if (uid.isEmpty) return;
    final userRef = _db.collection('users').doc(uid);
    final rideRef = _db.collection('intercity_drivers').doc(uid);
    await _db.runTransaction<void>((tx) async {
      final user = await tx.get(userRef);
      final ride = await tx.get(rideRef);
      if (!ride.exists) return;
      final u = user.data() ?? const <String, dynamic>{};
      final desired = user.exists
          ? RideAgeRange.consented(
              consent: u[RideAgeRange.consentField], birthDate: (u['birthDate'] ?? '').toString(), now: now)
          : null;
      final w = driverAgeRangeWrite(current: ride.data()?['driverAgeRange'], desired: desired);
      if (!w.write) return;
      tx.update(rideRef, {'driverAgeRange': w.value ?? FieldValue.delete()});
    });
  }
}
