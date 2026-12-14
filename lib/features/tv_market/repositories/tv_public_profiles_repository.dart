import 'package:cloud_firestore/cloud_firestore.dart';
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

  Future<bool> isFollowing({
    required String viewerId,
    required String targetId,
  }) async {
    final viewer = canonicalPhoneId(viewerId);
    final target = canonicalPhoneId(targetId);
    if (viewer.isEmpty || target.isEmpty) return false;
    try {
      final snap =
          await _col.doc(target).collection('followers').doc(viewer).get();
      return snap.exists;
    } catch (_) {
      return false;
    }
  }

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

  /// Обуна ёқиш/ўчириш — `followerCount` ±1. Ўзига обуна бўлиш рад этилади.
  Future<bool> toggleFollow({
    required String viewerId,
    required String targetId,
  }) async {
    final viewer = canonicalPhoneId(viewerId);
    final target = canonicalPhoneId(targetId);
    if (viewer.isEmpty || target.isEmpty || viewer == target) return false;
    final targetRef = _col.doc(target);
    final followerRef = targetRef.collection('followers').doc(viewer);
    return _db.runTransaction((tx) async {
      final followerSnap = await tx.get(followerRef);
      final targetSnap = await tx.get(targetRef);
      if (followerSnap.exists) {
        tx.delete(followerRef);
        if (targetSnap.exists) {
          tx.update(targetRef, {'followerCount': FieldValue.increment(-1)});
        }
        return false;
      }
      tx.set(followerRef, {'createdAt': FieldValue.serverTimestamp()});
      if (targetSnap.exists) {
        tx.update(targetRef, {'followerCount': FieldValue.increment(1)});
      }
      return true;
    });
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
}
