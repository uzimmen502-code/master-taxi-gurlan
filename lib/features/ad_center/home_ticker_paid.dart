import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../core/geo/geo_context.dart';
import '../../models/home_ticker_ad.dart';
import '../splash_ad/splash_ad.dart' show SplashAd, SplashAdRotation;

/// Бош экран тепа банерига ПУЛЛИК реклама (эга 2026-11-29: «қўш»). Манба — `home_ticker_paid/{orderId}`
/// (ёзиш ФАҚАТ сервер модерация тасдиғида, `functions/splash_ads.js` `home_top_ticker` жойи; rules — фақат
/// `visible == true`). Админ матнлари (`home_ticker_ads`) ўзгармайди.
@immutable
class HomeTickerPaidAd {
  const HomeTickerPaidAd({
    required this.id,
    required this.title,
    this.caption = '',
    this.logoUrl = '',
    this.linkUrl = '',
    this.weight = 1,
    this.startAt,
    this.endAt,
    this.districts = const [],
    this.regionIds = const [],
  });

  final String id;
  final String title;
  final String caption;
  final String logoUrl;

  /// Фақат `https://` (сервер ҳам шуни текширади); бўш — босилганда ҳеч нарса.
  final String linkUrl;

  /// Айланишдаги улуш — кунига тўланган сумма (splash билан бир хил).
  final int weight;
  final DateTime? startAt;
  final DateTime? endAt;
  final List<String> districts;
  final List<String> regionIds;

  static HomeTickerPaidAd? fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data();
    if (d == null || d['visible'] != true) return null;
    final title = '${d['title'] ?? ''}'.trim();
    if (title.isEmpty) return null;
    DateTime? at(Object? v) => v is Timestamp ? v.toDate() : null;
    List<String> list(Object? v) => [if (v is List) for (final x in v) '$x'];
    final w = d['weight'];
    return HomeTickerPaidAd(
      id: doc.id,
      title: title,
      caption: '${d['caption'] ?? ''}'.trim(),
      logoUrl: '${d['logoUrl'] ?? ''}'.trim(),
      linkUrl: '${d['linkUrl'] ?? ''}'.trim(),
      weight: w is num && w >= 1 ? w.toInt() : 1,
      startAt: at(d['startAt']),
      endAt: at(d['endAt']),
      districts: list(d['districts']),
      regionIds: list(d['regionIds']),
    );
  }

  /// Ҳозир кўрсатиш мумкинми: `startAt ≤ now < endAt` ва ҳудуд (splash қоидаси билан бир хил).
  bool isEligible(DateTime now, String districtId, String regionId) {
    final s = startAt, e = endAt;
    if (s == null || e == null || now.isBefore(s) || !now.isBefore(e)) return false;
    return (districts.isEmpty && regionIds.isEmpty) ||
        (districtId.isNotEmpty && districts.contains(districtId)) ||
        (regionId.isNotEmpty && regionIds.contains(regionId));
  }

  bool get hasLink => linkUrl.startsWith('https://');
}

/// Банерда кўрсатиладиган битта элемент: админ матни ёки пуллик реклама.
@immutable
class HomeTickerItem {
  const HomeTickerItem.admin(HomeTickerAd this.admin) : paid = null;
  const HomeTickerItem.paid(HomeTickerPaidAd this.paid) : admin = null;

  final HomeTickerAd? admin;
  final HomeTickerPaidAd? paid;

  bool get isPaid => paid != null;
  String get id => paid != null ? 'p_${paid!.id}' : 'a_${admin!.id}';
}

/// Шошилинч админ эълони шу устуворликдан бошлаб (админ панелида 0–100; PROPOSED 2026-11-29 — эга тасдиғи кутилмоқда).
const int kHomeTickerUrgentPriority = 90;

/// Айланиш тартиби (эга 2026-11-29; PROPOSED тафсилот):
///  * шошилинч админ эълонлари ([kHomeTickerUrgentPriority] ва юқори) — доим олдин;
///  * пуллик реклама улуши ≤ 50 %: ҳар админ элементидан кейин биттадан пуллик (админ матни бўлмаса — сукут
///    матн ўрнида [null] элемент, яъни баннер ўз сукут матнини кўрсатади);
///  * пулликлар ичида — кунлик тўлов оғирлиги бўйича smooth weighted round-robin (splash билан бир хил усул).
/// [orderedAdmin] — `HomeInfoTicker.displayOrder` натижаси (устуворлик тартибида). Қайтарилган рўйхатдаги `null` —
/// сукут матн.
List<HomeTickerItem?> homeTickerRotation(List<HomeTickerAd> orderedAdmin, List<HomeTickerPaidAd> paid) {
  final urgent = [for (final a in orderedAdmin) if (a.priority >= kHomeTickerUrgentPriority) HomeTickerItem.admin(a)];
  final regular = [for (final a in orderedAdmin) if (a.priority < kHomeTickerUrgentPriority) HomeTickerItem.admin(a)];
  final List<HomeTickerItem?> base = [...urgent, ...regular];
  if (paid.isEmpty) return base;
  if (base.isEmpty) base.add(null); // сукут матн ҳам пуллик билан навбатлашади (улуш ≤ 50 %)
  final seq = homeTickerPaidSequence(paid);
  final n = base.length > seq.length ? base.length : seq.length;
  return [
    for (var i = 0; i < n; i++) ...[base[i % base.length], HomeTickerItem.paid(seq[i % seq.length])],
  ];
}

/// Пуллик рекламалар кетма-кетлиги: Σweight қадам SWRR (`SplashAdRotation`), кетма-кет такрор битта қилинади.
/// Бир давр ичида ҳар реклама камида бир марта. Оғирлик катта бўлса, кетма-кетликка кўпроқ тушади.
List<HomeTickerPaidAd> homeTickerPaidSequence(List<HomeTickerPaidAd> paid) {
  if (paid.length <= 1) return List.of(paid);
  // Оғирликлар нисбати сақланган ҳолда кичрайтирилади (сўмдаги катта сонлар узун рўйхат бермасин).
  final minW = paid.map((p) => p.weight).reduce((a, b) => a < b ? a : b);
  final byId = {for (final p in paid) p.id: p};
  final ads = [
    for (final p in paid)
      SplashAd(id: p.id, version: 1, weight: (p.weight / minW).round().clamp(1, 5)),
  ];
  final total = ads.fold<int>(0, (s, a) => s + a.weight);
  var state = <String, int>{};
  final out = <HomeTickerPaidAd>[];
  for (var i = 0; i < total; i++) {
    final (pick, next) = SplashAdRotation.next(ads, state);
    state = next;
    final p = byId[pick!.id]!;
    if (out.isEmpty || out.last.id != p.id) out.add(p);
  }
  while (out.length > 1 && out.last.id == out.first.id) {
    out.removeLast();
  }
  return out;
}

/// `home_ticker_paid` ўқиш: бир марта (бош экран очилганда / тортиб янгилашда), ҳудуд калити бўйича (37-банд).
class HomeTickerPaidRepository {
  HomeTickerPaidRepository({FirebaseFirestore? db}) : _db = db;

  final FirebaseFirestore? _db;
  static const limit = 30;

  Future<List<HomeTickerPaidAd>> fetchForActiveArea({DateTime? now}) async {
    final area = GeoContext.active;
    final keys = SplashAd.areaQueryKeys(area.districtId, area.regionId);
    final snap = await (_db ?? FirebaseFirestore.instance)
        .collection('home_ticker_paid')
        .where('visible', isEqualTo: true)
        .where('areaKeys', arrayContainsAny: keys)
        .limit(limit)
        .get();
    final t = now ?? DateTime.now();
    return [
      for (final d in snap.docs)
        if (HomeTickerPaidAd.fromDoc(d) case final ad? when ad.isEligible(t, area.districtId, area.regionId)) ad,
    ];
  }
}
