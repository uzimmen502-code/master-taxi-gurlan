import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';

import '../domain/tutor.dart';

/// «Ўқув марказлари ва репетиторлар» (эга 2026-11-28) — `functions/tutors.js` билан алоқа.
/// Ёзув ФАҚАТ callable орқали (rules: client write = false); ўқиш — оммавий `tutor_cards`, эгаси ўз профилини.
class TutorsRepository {
  TutorsRepository({FirebaseFirestore? firestore, FirebaseFunctions? functions})
      : _firestore = firestore,
        _functions = functions;

  final FirebaseFirestore? _firestore;
  final FirebaseFunctions? _functions;
  FirebaseFirestore get _db => _firestore ?? FirebaseFirestore.instance;
  FirebaseFunctions get _fns => _functions ?? FirebaseFunctions.instance;

  /// Бир сўровда энг кўпи (фан × ҳудуд). Тартиб — мижозда ([arrangeTutors]).
  static const fetchLimit = 300;

  List<TutorCard> _parse(QuerySnapshot<Map<String, dynamic>> s) => [
        for (final d in s.docs)
          if (TutorCard.tryFromMap(d.id, d.data()) case final c?) c,
      ];

  /// Махфийлик 2-қисм S4 (эга 2026-12-15, шартнома §7): карточкалар ва алоқа — ноаниқ `tc_…` ID'ли v2
  /// коллекциялар (эски `tutor_cards/{телефон}` — фақат эски APK'лар учун, cutoff'гача). v2 ҳали тўлдирилмаган
  /// бўлса (сервер backfill'и) — рўйхат бўш; телефон калитли v1 ўқилмайди.
  static const cardsCollection = 'tutor_cards_v2';
  static const contactsCollection = 'tutor_contacts_v2';

  /// Фан бўйича карточкалар: `listKeys array-contains-any` (бир майдон — композит индекс керак эмас).
  Future<List<TutorCard>> fetchCards(List<String> keys) async {
    if (keys.isEmpty) return const [];
    final s = await _db
        .collection(cardsCollection)
        .where('listKeys', arrayContainsAny: keys.take(30).toList())
        .limit(fetchLimit)
        .get();
    return _parse(s);
  }

  /// Ихтиёрий телефон (фақат телефон билан кирган фойдаланувчи; йўқ бўлса — ''). [tutorId] — карточканинг
  /// `tutorId`'и (`tc_…`).
  Future<String> fetchPhone(String tutorId) async {
    final s = await _db.collection(contactsCollection).doc(tutorId).get();
    return '${s.data()?['phone'] ?? ''}';
  }

  /// Эгасининг профили (йўқ ёки эгаси ўчирган бўлса — `null`: кабинет яна «рўйхатдан ўтиш»ни кўрсатади).
  Future<TutorProfile?> fetchMine(String phone) async {
    final s = await _db.collection('tutor_profiles').doc(phone).get();
    final d = s.data();
    final p = d == null ? null : TutorProfile.tryFromMap(s.id, d);
    return p == null || p.ownerDeleted ? null : p;
  }

  /// Эга карточкасини яширади / қайта кўрсатади (`tutorSetMyProfileState`, эга 2026-12-03). Қайтади — кўринадими.
  Future<bool> setMyVisibility({required bool visible}) async {
    final res = await _fns.httpsCallable('tutorSetMyProfileState').call<Object?>({'state': visible ? 'active' : 'hidden'});
    final d = res.data is Map ? res.data as Map : const {};
    return d['listed'] == true;
  }

  /// Эга профилини ўчиради (`tutorDeleteMyProfile`, юмшоқ: карточка йўқолади, бепул давр рақамда сақланади).
  Future<void> deleteMine() async {
    await _fns.httpsCallable('tutorDeleteMyProfile').call<Object?>(const {});
  }

  Future<TutorStats> fetchMyStats(String phone) async {
    final s = await _db.collection('tutor_stats').doc(phone).get();
    return TutorStats.fromMap(s.data());
  }

  /// `tutorSaveProfile` → `{created, listed}`. Хато — [FirebaseFunctionsException] (`details.code`).
  Future<({bool created, bool listed})> save(Map<String, dynamic> profile) async {
    final res = await _fns.httpsCallable('tutorSaveProfile').call<Object?>({'profile': profile});
    final d = res.data is Map ? res.data as Map : const {};
    return (created: d['created'] == true, listed: d['listed'] != false);
  }

  /// Кўриш / Telegram'га ўтиш / телефон — ўқитувчи кабинети статистикаси (хато — жим, UX'га таъсир қилмайди).
  Future<void> track(String tutorId, String kind) async {
    try {
      await _fns.httpsCallable('tutorTrack').call<Object?>({'tutorId': tutorId, 'kind': kind});
    } catch (e) {
      debugPrint('[Tutors] TUTOR_TRACK_FAILED: $e');
    }
  }

  // ─── Админ: ФАҚАТ фаоллаштириш / вақтинча яшириш (эга 2026-11-28) ───

  Future<List<({String id, Map<String, dynamic> data})>> adminList({int limit = 300}) async {
    final s = await _db.collection('tutor_profiles').orderBy('createdAt', descending: true).limit(limit).get();
    return [for (final d in s.docs) (id: d.id, data: d.data())];
  }

  Future<void> adminSetState(String tutorId, {required bool active, String reason = ''}) async {
    await _fns.httpsCallable('adminTutorSetState').call<Object?>({
      'tutorId': tutorId,
      'state': active ? 'active' : 'hidden',
      if (reason.trim().isNotEmpty) 'reason': reason.trim(),
    });
  }
}

/// Сервер хатоси кодидан фойдаланувчи матни калити (`tutor_err_<code>`; номаълум — умумий).
String tutorErrorKey(Object e) {
  final code = e is FirebaseFunctionsException && e.details is Map ? '${(e.details as Map)['code'] ?? ''}' : '';
  return kTutorErrorCodes.contains(code) ? 'tutor_err_${code.toLowerCase()}' : 'tutor_err_generic';
}

/// Сервер `TEXT` кодлари — ҳар бирига `tutor_err_<code>` калити бор.
const kTutorErrorCodes = <String>{
  'NAME_INVALID', 'PHOTO_INVALID', 'SUBJECTS_REQUIRED', 'CENTER_NAME_REQUIRED', 'AREA_REQUIRED',
  'PRICE_REQUIRED', 'PRICE_INVALID', 'TELEGRAM_INVALID', 'PHONE_INVALID', 'UNAUTHENTICATED',
};
