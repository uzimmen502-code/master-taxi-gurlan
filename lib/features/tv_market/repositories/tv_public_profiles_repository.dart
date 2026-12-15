import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../../core/utils/formatters.dart';
import '../models/tv_clip.dart';

/// Жойлаштирувчи «визиткаси» — лента устидаги исм ва расм.
class TvPublicCard {
  const TvPublicCard({this.name = '', this.photoUrl = ''});
  final String name;
  final String photoUrl;
}

/// Канал сарлавҳаси учун БИТТА ўқишда ҳамма маълумот (T7, эга 2026-12-07): аввал шу ҳужжат
/// исм, расм, жами кўриш ва обуначилар учун 3–4 марта алоҳида ўқиларди.
class TvPublicProfile {
  const TvPublicProfile({
    this.name = '',
    this.photoUrl = '',
    this.totalViewCount = 0,
    this.followerCount = 0,
  });
  final String name;
  final String photoUrl;
  final int totalViewCount;
  final int followerCount;
}

/// Оммавий жойлаштирувчи исми — `tv_public_profiles/{phone}`.
/// `users` ўқилмайди; роликдаги исм бўш бўлса шу ердан олинади.
class TvPublicProfilesRepository {
  TvPublicProfilesRepository({FirebaseFirestore? db}) : _dbOverride = db;

  /// Эга 2026-12-15: `FirebaseFirestore.instance` биринчи ЎҚИШда олинади (аввал конструкторда) —
  /// барча визиткалар маълум бўлса ([fetchCards] `known`) Firestore'га умуман тегилмайди.
  final FirebaseFirestore? _dbOverride;
  FirebaseFirestore get _db => _dbOverride ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _col =>
      _db.collection('tv_public_profiles');

  /// Визиткалар сеанс кеши (T2, эга 2026-12-07): лента «яна юклаш»да аввалги ҲАММА эгаларнинг
  /// профилини қайта ўқирди. [cardsTtl] — исм/расм ўзгарса шунча вақтда янгиланади.
  static final Map<String, ({TvPublicCard card, DateTime at})> _cards = {};
  static const cardsTtl = Duration(minutes: 10);

  @visibleForTesting
  static void clearCardsCache() => _cards.clear();

  /// Тест учун: битта эга визиткасини Firestore ўрнига беради (`TvFeedCdn.getOverride` каби).
  @visibleForTesting
  static Future<TvPublicCard> Function(String id)? readCardOverride;

  /// Исм ва расм — ҳар эга учун БИТТА ўқиш (аввал [fetchMany] ва [fetchPhotos] ўша ҳужжатни
  /// икки марта ўқирди), исм йўқ бўлса — дўкон номи (`tv_shops`). Кешдагилар қайта ўқилмайди.
  ///
  /// [known] (эга 2026-12-15): каноник id → сервер CDN лентасига қўйган визитка ([TvFeedOwner]). Бу эгалар
  /// ЎҚИЛМАЙДИ ва кешланмайди (кеш — фақат ўқилганлар); янгироқ кеш (≤ [cardsTtl]) бўлса — кеш устун.
  Future<Map<String, TvPublicCard>> fetchCards(
    Iterable<String> phones, {
    DateTime? now,
    Map<String, TvPublicCard> known = const {},
  }) async {
    final t = now ?? DateTime.now();
    final ids = phones.map(canonicalPhoneId).where((id) => id.isNotEmpty).toSet();
    final out = <String, TvPublicCard>{};
    final missing = <String>[];
    for (final id in ids) {
      final hit = _cards[id];
      final fromFeed = known[id];
      if (hit != null && t.difference(hit.at) < cardsTtl) {
        out[id] = hit.card;
      } else if (fromFeed != null) {
        out[id] = fromFeed;
      } else {
        missing.add(id);
      }
    }
    await Future.wait(missing.map((id) async {
      try {
        final card = await (readCardOverride?.call(id) ?? _readCard(id));
        _cards[id] = (card: card, at: t);
        out[id] = card;
      } catch (_) {
        // Ўқилмади — кешланмайди, кейинги сафар қайта уринилади.
      }
    }));
    return out;
  }

  Future<TvPublicCard> _readCard(String id) async {
    final snap = await _col.doc(id).get();
    var name = tvOwnerDisplayName((snap.data()?['name'] ?? '') as String);
    final photo = ((snap.data()?['photoUrl'] ?? '') as String).trim();
    if (name.isEmpty) {
      final shop = await _db.collection('tv_shops').doc(id).get();
      name = tvOwnerDisplayName((shop.data()?['name'] ?? '') as String);
    }
    return TvPublicCard(name: name, photoUrl: photo);
  }

  /// Канал/дўкон сарлавҳаси: исм, расм, жами кўриш, обуначилар — битта ўқиш (+ исм бўлмаса
  /// дўкон номи). Ўқилмаса — бўш профиль (сарлавҳа аввалгидек 0 кўрсатади).
  Future<TvPublicProfile> fetchProfile(String phone, {bool shopNameFallback = true}) async {
    final id = canonicalPhoneId(phone);
    if (id.isEmpty) return const TvPublicProfile();
    try {
      final d = (await _col.doc(id).get()).data() ?? const <String, dynamic>{};
      var name = tvOwnerDisplayName((d['name'] ?? '') as String);
      if (name.isEmpty && shopNameFallback) {
        final shop = await _db.collection('tv_shops').doc(id).get();
        name = tvOwnerDisplayName((shop.data()?['name'] ?? '') as String);
      }
      return TvPublicProfile(
        name: name,
        photoUrl: ((d['photoUrl'] ?? '') as String).trim(),
        totalViewCount: (d['totalViewCount'] as num?)?.toInt() ?? 0,
        followerCount: (d['followerCount'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return const TvPublicProfile();
    }
  }

  Future<void> upsert({required String uid, required String name}) async {
    final id = canonicalPhoneId(uid);
    final display = tvOwnerDisplayName(name);
    if (id.isEmpty || display.isEmpty) return;
    await _col.doc(id).set({
      'name': display,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    final hit = _cards[id];
    if (hit != null) _cards[id] = (card: TvPublicCard(name: display, photoUrl: hit.card.photoUrl), at: hit.at);
  }

  Future<void> upsertPhoto({required String uid, required String photoUrl}) async {
    final id = canonicalPhoneId(uid);
    if (id.isEmpty || photoUrl.trim().isEmpty) return;
    await _col.doc(id).set({
      'photoUrl': photoUrl.trim(),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    final hit = _cards[id];
    if (hit != null) _cards[id] = (card: TvPublicCard(name: hit.card.name, photoUrl: photoUrl.trim()), at: hit.at);
  }

  /// Оммaviy профиль расмлари — топилмаган телефонлар натижада йўқ.
  Future<Map<String, String>> fetchPhotos(Iterable<String> phones) async {
    final ids = phones
        .map(canonicalPhoneId)
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();
    if (ids.isEmpty) return const {};
    final out = <String, String>{};
    await Future.wait(ids.map((id) async {
      try {
        final snap = await _col.doc(id).get();
        final url = ((snap.data()?['photoUrl'] ?? '') as String).trim();
        if (url.isNotEmpty) out[id] = url;
      } catch (_) {}
    }));
    return out;
  }

  Future<Map<String, String>> fetchMany(Iterable<String> phones) async {
    final ids = phones
        .map(canonicalPhoneId)
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();
    if (ids.isEmpty) return const {};
    final out = <String, String>{};
    await Future.wait(ids.map((id) async {
      try {
        final snap = await _col.doc(id).get();
        final n = tvOwnerDisplayName((snap.data()?['name'] ?? '') as String);
        if (n.isNotEmpty) out[id] = n;
      } catch (_) {}
    }));
    final missing = ids.where((id) => !out.containsKey(id)).toList();
    if (missing.isEmpty) return out;
    await Future.wait(missing.map((id) async {
      try {
        final snap = await _db.collection('tv_shops').doc(id).get();
        final n = tvOwnerDisplayName((snap.data()?['name'] ?? '') as String);
        if (n.isNotEmpty) out[id] = n;
      } catch (_) {}
    }));
    return out;
  }

  // Махфийлик 2-қисм (эга 2026-12-15, шартнома §4.2): обуна ҳолати ва ёқиш/ўчириш — фақат `tvFollow` ([follow]);
  // `followers/{телефон}` ҳужжатларини илова энди ўзи ўқимайди/ёзмайди (аввалги `isFollowing`/`toggleFollow`).

  Future<int> fetchFollowerCount(String targetId) async {
    final id = canonicalPhoneId(targetId);
    if (id.isEmpty) return 0;
    try {
      final snap = await _col.doc(id).get();
      return (snap.data()?['followerCount'] as num?)?.toInt() ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// Kanal statistikasi — `totalViewCount` (ixtiyoriy).
  Future<int> fetchTotalViewCount(String phone) async {
    final id = canonicalPhoneId(phone);
    if (id.isEmpty) return 0;
    try {
      final snap = await _col.doc(id).get();
      return (snap.data()?['totalViewCount'] as num?)?.toInt() ?? 0;
    } catch (_) {
      return 0;
    }
  }

  // ── Махфийлик 2-қисм (эга 2026-12-15, шартнома `docs/privacy2_contract.md` §3–4.2) ─────────────────────────
  // БОШҚА эганинг оммавий маълумоти — телефонсиз uid кўзгуларидан: `tv_public_profiles_u/{ownerUid}` ва
  // `tv_shops_u/{ownerUid}` (сервер ёзади; `get` ҳаммага). Обуна — `tvFollow` callable. Ҳужжат йўқ = профил/дўкон йўқ
  // (бўш профиль; илова йиқилмайди). Ўз профилини ёзиш ([upsert], [upsertPhoto]) — аввалгидек телефон ҳужжатига.

  CollectionReference<Map<String, dynamic>> get _colU => _db.collection('tv_public_profiles_u');

  /// uid визиткалари сеанс кеши (телефон кешидан алоҳида — калитлар аралашмасин).
  static final Map<String, ({TvPublicCard card, DateTime at})> _cardsU = {};

  @visibleForTesting
  static void clearUidCardsCache() => _cardsU.clear();

  /// Тест учун: uid → визитка (Firestore ўрнига).
  @visibleForTesting
  static Future<TvPublicCard> Function(String ownerUid)? readUidCardOverride;

  /// Тест учун: `tvFollow` сўрови → жавоби (callable ўрнига).
  @visibleForTesting
  static Future<Map<String, dynamic>> Function(Map<String, dynamic> request)? followCallOverride;

  /// [fetchCards] нинг uid варианти: кешдагилар ва [known] (сервер CDN визиткаси) ўқилмайди; ўқилмагани кешланмайди.
  Future<Map<String, TvPublicCard>> fetchCardsByUid(
    Iterable<String> ownerUids, {
    DateTime? now,
    Map<String, TvPublicCard> known = const {},
  }) async {
    final t = now ?? DateTime.now();
    final ids = ownerUids.map((u) => u.trim()).where((u) => u.isNotEmpty).toSet();
    final out = <String, TvPublicCard>{};
    final missing = <String>[];
    for (final id in ids) {
      final hit = _cardsU[id];
      final fromFeed = known[id];
      if (hit != null && t.difference(hit.at) < cardsTtl) {
        out[id] = hit.card;
      } else if (fromFeed != null) {
        out[id] = fromFeed;
      } else {
        missing.add(id);
      }
    }
    await Future.wait(missing.map((id) async {
      try {
        final card = await (readUidCardOverride?.call(id) ?? _readUidCard(id));
        _cardsU[id] = (card: card, at: t);
        out[id] = card;
      } catch (_) {
        // Ўқилмади — кешланмайди.
      }
    }));
    return out;
  }

  Future<TvPublicCard> _readUidCard(String uid) async {
    final d = (await _colU.doc(uid).get()).data() ?? const <String, dynamic>{};
    var name = tvOwnerDisplayName((d['name'] ?? '') as String);
    if (name.isEmpty) {
      final shop = await _db.collection('tv_shops_u').doc(uid).get();
      name = tvOwnerDisplayName((shop.data()?['name'] ?? '') as String);
    }
    return TvPublicCard(name: name, photoUrl: ((d['photoUrl'] ?? '') as String).trim());
  }

  /// Канал/дўкон сарлавҳаси uid бўйича ([fetchProfile] нинг uid варианти). Ўқилмаса/йўқ — бўш профиль.
  Future<TvPublicProfile> fetchProfileByUid(String ownerUid, {bool shopNameFallback = true}) async {
    final uid = ownerUid.trim();
    if (uid.isEmpty) return const TvPublicProfile();
    try {
      final d = (await _colU.doc(uid).get()).data() ?? const <String, dynamic>{};
      var name = tvOwnerDisplayName((d['name'] ?? '') as String);
      if (name.isEmpty && shopNameFallback) {
        final shop = await _db.collection('tv_shops_u').doc(uid).get();
        name = tvOwnerDisplayName((shop.data()?['name'] ?? '') as String);
      }
      return TvPublicProfile(
        name: name,
        photoUrl: ((d['photoUrl'] ?? '') as String).trim(),
        totalViewCount: (d['totalViewCount'] as num?)?.toInt() ?? 0,
        followerCount: (d['followerCount'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return const TvPublicProfile();
    }
  }

  /// `tvFollow({ownerUid, op})` (шартнома §4.2): `get` | `follow` | `unfollow` — идемпотент, сервер ўша эски
  /// `followers/{телефон}` ҳужжатларини ёзади (эски APK билан бир хил ҳисоб). Хато — [TvFollowException].
  Future<({bool following, int followerCount})> follow(String ownerUid, {required String op}) async {
    final uid = ownerUid.trim();
    if (uid.isEmpty) throw const TvFollowException('INVALID_REQUEST');
    final req = <String, dynamic>{'ownerUid': uid, 'op': op};
    Map<String, dynamic> data;
    try {
      final o = followCallOverride;
      if (o != null) {
        data = await o(req);
      } else {
        final res = await FirebaseFunctions.instance.httpsCallable('tvFollow').call<Object?>(req);
        data = res.data is Map ? Map<String, dynamic>.from(res.data as Map) : const {};
      }
    } on FirebaseFunctionsException catch (e) {
      final details = e.details is Map ? e.details as Map : const {};
      final code = '${details['code'] ?? ''}'.trim();
      throw TvFollowException(code.isNotEmpty ? code : (e.code == 'unauthenticated' ? 'UNAUTHENTICATED' : 'FOLLOW_FAILED'));
    }
    if (data['ok'] != true) throw const TvFollowException('FOLLOW_FAILED');
    return (following: data['following'] == true, followerCount: (data['followerCount'] as num?)?.toInt() ?? 0);
  }
}

/// `tvFollow` хатоси (`details.code`: `UNAUTHENTICATED`, `PHONE_LOGIN_REQUIRED`, `OWNER_NOT_FOUND`, `SELF_FOLLOW` …).
class TvFollowException implements Exception {
  const TvFollowException(this.code);
  final String code;

  /// Кириш керак (меҳмон/аноним) — фойдаланувчига «Обуна бўлиш учун киринг».
  bool get needsLogin => code == 'UNAUTHENTICATED' || code == 'PHONE_LOGIN_REQUIRED';

  @override
  String toString() => 'TvFollowException($code)';
}
