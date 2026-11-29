import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../core/geo/geo_context.dart';
import '../splash_ad/splash_ad.dart' show SplashAd;
import '../tv_market/models/tv_clip.dart';

/// Бош экран реклама каруселлари банери — ПУЛЛИК (эга 2026-11-29). Манба — `home_banner_paid/{orderId}` (ёзиш ФАҚАТ
/// сервер модерация тасдиғида, `functions/splash_ads.js` `home_banner` жойи; rules — фақат `visible == true`).
/// Босилганда: AVA ичидаги дўкон/бизнес ([publicId], телефонсиз доимий ҳавола) ёки ташқи [linkUrl]; видео бўлса
/// «▶ Видео» тугмаси AVAGram клипини ([videoClipId]) очади.
@immutable
class HomeBannerPaidAd {
  const HomeBannerPaidAd({
    required this.id,
    required this.imageUrl,
    this.publicId = '',
    this.linkUrl = '',
    this.videoClipId = '',
    this.videoActive = false,
    this.weight = 1,
    this.startAt,
    this.endAt,
    this.districts = const [],
    this.regionIds = const [],
  });

  final String id;
  final String imageUrl;
  final String publicId;

  /// Фақат `https://` (сервер ҳам текширади).
  final String linkUrl;
  final String videoClipId;

  /// Видео клипи AVAGram'да фаол (бошланиш вақти келган) — шундан кейингина «▶ Видео» тугмаси.
  final bool videoActive;

  /// Айланишдаги улуш — бир туманга тушадиган кунлик тўлов (сервер ҳисоблайди; splash/тепа банер билан бир хил).
  final int weight;
  final DateTime? startAt;
  final DateTime? endAt;
  final List<String> districts;
  final List<String> regionIds;

  /// Телефонда сақлаш учун (эга 2026-11-30: бош экран каруселлари кечикмасин) — [HomeCardHints].
  Map<String, Object?> toJson() => {
        'id': id, 'imageUrl': imageUrl, 'publicId': publicId, 'linkUrl': linkUrl, 'videoClipId': videoClipId,
        'videoActive': videoActive, 'weight': weight, 'startAt': startAt?.millisecondsSinceEpoch,
        'endAt': endAt?.millisecondsSinceEpoch, 'districts': districts, 'regionIds': regionIds,
      };

  static HomeBannerPaidAd? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}';
    final imageUrl = '${raw['imageUrl'] ?? ''}';
    if (id.isEmpty || imageUrl.isEmpty) return null;
    DateTime? at(Object? v) => v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;
    List<String> list(Object? v) => [if (v is List) for (final x in v) '$x'];
    final w = raw['weight'];
    return HomeBannerPaidAd(
      id: id, imageUrl: imageUrl, publicId: '${raw['publicId'] ?? ''}', linkUrl: '${raw['linkUrl'] ?? ''}',
      videoClipId: '${raw['videoClipId'] ?? ''}', videoActive: raw['videoActive'] == true,
      weight: w is int && w >= 1 ? w : 1, startAt: at(raw['startAt']), endAt: at(raw['endAt']),
      districts: list(raw['districts']), regionIds: list(raw['regionIds']),
    );
  }

  bool get hasVideo => videoClipId.isNotEmpty && videoActive;
  bool get hasPage => publicId.isNotEmpty;
  bool get hasLink => linkUrl.startsWith('https://');

  static HomeBannerPaidAd? fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data();
    if (d == null || d['visible'] != true) return null;
    final imageUrl = '${d['imageUrl'] ?? ''}'.trim();
    if (imageUrl.isEmpty) return null;
    DateTime? at(Object? v) => v is Timestamp ? v.toDate() : null;
    List<String> list(Object? v) => [if (v is List) for (final x in v) '$x'];
    final w = d['weight'];
    return HomeBannerPaidAd(
      id: doc.id,
      imageUrl: imageUrl,
      publicId: '${d['publicId'] ?? ''}'.trim(),
      linkUrl: '${d['linkUrl'] ?? ''}'.trim(),
      videoClipId: '${d['videoClipId'] ?? ''}'.trim(),
      videoActive: d['videoActive'] == true,
      weight: w is num && w >= 1 ? w.toInt() : 1,
      startAt: at(d['startAt']),
      endAt: at(d['endAt']),
      districts: list(d['districts']),
      regionIds: list(d['regionIds']),
    );
  }

  /// Ҳозир кўрсатиш мумкинми: `startAt ≤ now < endAt` ва ҳудуд (splash/тепа банер қоидаси билан бир хил).
  bool isEligible(DateTime now, String districtId, String regionId) {
    final s = startAt, e = endAt;
    if (s == null || e == null || now.isBefore(s) || !now.isBefore(e)) return false;
    return (districts.isEmpty && regionIds.isEmpty) ||
        (districtId.isNotEmpty && districts.contains(districtId)) ||
        (regionId.isNotEmpty && regionIds.contains(regionId));
  }
}

/// `home_banner_paid` ўқиш: бир марта (бош экран очилганда / тортиб янгилашда), ҳудуд калити бўйича (37-банд).
class HomeBannerPaidRepository {
  HomeBannerPaidRepository({FirebaseFirestore? db, this.collection = 'home_banner_paid'}) : _db = db;

  final FirebaseFirestore? _db;

  /// Эга 2026-11-30: тепа банер ҳам расмли карусел — [tickerCollection] (сервер ўша шаклда ёзади, rules/индекс бир хил).
  final String collection;

  /// Тепа карусел пуллик слайдлари манбаи.
  static const tickerCollection = 'home_ticker_paid';

  /// Харажат ҳимояси (PROPOSED): бир ҳудудда фаол банерлар амалда бундан анча кам.
  static const limit = 100;

  /// Банер видеоси (AVAGram клипи) — фақат фаол ва ижро этиладиган бўлса; акс ҳолда `null`.
  Future<TvClip?> fetchVideoClip(String clipId) async {
    if (clipId.isEmpty) return null;
    final snap = await (_db ?? FirebaseFirestore.instance).collection('tv_clips').doc(clipId).get();
    if (!snap.exists) return null;
    final clip = TvClip.fromFirestore(snap);
    return clip.status == 'active' && clip.isPlayable ? clip : null;
  }

  /// [includeUpcoming] (тепа карусел, эга 2026-11-29 қоидаси): тугамаган, лекин ҳали бошланмаганлари ҳам — карусел
  /// ҳар даврда `isEligible` ни ўзи текширади (бошланган заҳоти чиқади).
  Future<List<HomeBannerPaidAd>> fetchForActiveArea({DateTime? now, bool includeUpcoming = false}) async {
    final area = GeoContext.active;
    final keys = SplashAd.areaQueryKeys(area.districtId, area.regionId);
    final snap = await (_db ?? FirebaseFirestore.instance)
        .collection(collection)
        .where('visible', isEqualTo: true)
        .where('areaKeys', arrayContainsAny: keys)
        .limit(limit)
        .get();
    final t = now ?? DateTime.now();
    return [
      for (final d in snap.docs)
        if (HomeBannerPaidAd.fromDoc(d) case final ad?
            when includeUpcoming
                ? ad.endAt != null && t.isBefore(ad.endAt!) && ad.isEligible(ad.startAt ?? t, area.districtId, area.regionId)
                : ad.isEligible(t, area.districtId, area.regionId))
          ad,
    ];
  }
}
