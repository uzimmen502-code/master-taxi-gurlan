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

  /// Айланишдаги улуш — бир туманга тушадиган кунлик тўлов (сервер ҳисоблайди, эга 2026-11-29; splash билан бир хил).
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
///  * пулликлар ичида — оғирлик (бир туманга тушадиган кунлик тўлов) ФОИЗ НИСБАТИДА ([homeTickerPaidSequence]).
/// [orderedAdmin] — `HomeInfoTicker.displayOrder` натижаси (устуворлик тартибида). Қайтарилган рўйхатдаги `null` —
/// сукут матн.
List<HomeTickerItem?> homeTickerRotation(List<HomeTickerAd> orderedAdmin, List<HomeTickerPaidAd> paid) {
  final urgent = [for (final a in orderedAdmin) if (a.priority >= kHomeTickerUrgentPriority) HomeTickerItem.admin(a)];
  final regular = [for (final a in orderedAdmin) if (a.priority < kHomeTickerUrgentPriority) HomeTickerItem.admin(a)];
  final List<HomeTickerItem?> base = [...urgent, ...regular];
  if (paid.isEmpty) return base;
  if (base.isEmpty) base.add(null); // сукут матн ҳам пуллик билан навбатлашади (улуш ≤ 50 %)
  final seq = homeTickerPaidSequence(paid);
  // Давр узунлиги пуллик кетма-кетликнинг КАРРАЛИСИ (эга 2026-11-29: фоиз нисбати бузилмасин) — ҳар пуллик
  // реклама ўз улушини тўлиқ олади; админ матнлари керак бўлса бир марта кўпроқ такрорланади.
  final rounds = (base.length + seq.length - 1) ~/ seq.length;
  final n = (rounds < 1 ? 1 : rounds) * seq.length;
  return [
    for (var i = 0; i < n; i++) ...[base[i % base.length], HomeTickerItem.paid(seq[i % seq.length])],
  ];
}

/// Пуллик давр узунлигининг юқори чегараси (нисбат шу аниқликда сақланади: 1 % гача).
const int kHomeTickerPaidMaxCycle = 100;

/// Пуллик рекламалар кетма-кетлиги (эга 2026-11-29: «кўпроқ тўлаганга ФОИЗ НИСБАТИДА устунлик»): ҳар реклама
/// бир даврда ўз оғирлигининг жамидаги улушига тенг марта чиқади (500 000 / 100 000 → 5 : 1). Оғирлик — сервер
/// ҳисоблаган бир туманга тушадиган кунлик тўлов. Усул — smooth weighted round-robin (`SplashAdRotation`, splash
/// билан бир хил): бир хил реклама иложи борича ораланади, кетма-кет такрор фақат унинг улуши ярмидан кўп
/// бўлгандагина (нисбат шуни талаб қилади). Аввалги `clamp(1, 5)` ва «кетма-кет такрорни олиб ташлаш» нисбатни
/// бузарди (икки реклама ҳар доим 50/50 бўлиб қоларди) — олиб ташланди. Экранда пулликлар орасида доим админ/сукут
/// матн бор, шунинг учун бир пуллик реклама ҳеч қачон икки марта ЁНМА-ЁН чиқмайди.
/// Давр: оғирликлар ЭКУБ га бўлинади; жами [kHomeTickerPaidMaxCycle] дан катта бўлса — нисбат сақланган ҳолда
/// кичрайтирилади (ҳар реклама камида 1).
List<HomeTickerPaidAd> homeTickerPaidSequence(List<HomeTickerPaidAd> paid) {
  if (paid.length <= 1) return List.of(paid);
  final units = homeTickerPaidUnits([for (final p in paid) p.weight]);
  final byId = {for (final p in paid) p.id: p};
  final ads = [for (var i = 0; i < paid.length; i++) SplashAd(id: paid[i].id, version: 1, weight: units[i])];
  final total = units.fold<int>(0, (s, u) => s + u);
  var state = <String, int>{};
  final out = <HomeTickerPaidAd>[];
  for (var i = 0; i < total; i++) {
    final (pick, next) = SplashAdRotation.next(ads, state);
    state = next;
    out.add(byId[pick!.id]!);
  }
  return out;
}

/// Оғирликлар → бир даврдаги чиқишлар сони (нисбат сақланади). Аввал ЭКУБ га бўлинади; жами [maxCycle] дан ошса —
/// `w × maxCycle / Σw` (яхлитлаб, камида 1).
List<int> homeTickerPaidUnits(List<int> weights, {int maxCycle = kHomeTickerPaidMaxCycle}) {
  final ws = [for (final w in weights) w < 1 ? 1 : w];
  int gcd(int a, int b) => b == 0 ? a : gcd(b, a % b);
  final g = ws.reduce(gcd);
  final reduced = [for (final w in ws) w ~/ g];
  final total = reduced.fold<int>(0, (s, w) => s + w);
  if (total <= maxCycle) return reduced;
  return [for (final w in reduced) (w * maxCycle / total).round().clamp(1, maxCycle)];
}

/// `home_ticker_paid` ўқиш: бир марта (бош экран очилганда / тортиб янгилашда), ҳудуд калити бўйича (37-банд).
class HomeTickerPaidRepository {
  HomeTickerPaidRepository({FirebaseFirestore? db}) : _db = db;

  final FirebaseFirestore? _db;
  static const limit = 30;

  /// [includeUpcoming] (эга 2026-11-29): тугамаган, лекин ҳали бошланмаганлари ҳам (банер ҳар алмашишда
  /// `isEligible` ни ўзи текширади — бошланган заҳоти чиқади).
  Future<List<HomeTickerPaidAd>> fetchForActiveArea({DateTime? now, bool includeUpcoming = false}) async {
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
        if (HomeTickerPaidAd.fromDoc(d) case final ad?
            when includeUpcoming
                ? ad.endAt != null && t.isBefore(ad.endAt!) && ad.isEligible(ad.startAt ?? t, area.districtId, area.regionId)
                : ad.isEligible(t, area.districtId, area.regionId))
          ad,
    ];
  }
}
