/// «Нарх воситалари» 1-босқич (эга 2026-12-13): сервер ҳар кеча ёзадиган «энг арзон нарх» индекси
/// (functions/sm_price_index.js, `smPriceIndexNightly`). Илова фақат ЎҚИЙДИ — ҳисоб серверда (44-банд).
///
/// * `sm_price_index/{regionId}` — вилоят: `rows: [{g, v, u, p, n, s?, id, p1?, p7?, d?}]`;
/// * `sm_price_index_groups/{groupId}` — гуруҳ: `rows: [{r, v, u, p, n, s?, id}]`.
///
/// `g` — гуруҳ, `v` — нав ('' — барча навлар), `u` — солиштириш бирлиги (кг/л/дона…; қадоқ 1 кг/л/дона нархида),
/// `p` — энг арзон ХАРИДОР нархи (бутун сўм, AVA ҳақи билан), `n` — таклифлар сони, `s` — улардаги турли сотувчилар
/// (эски ҳужжатда йўқ), `id` — энг арзон таклиф,
/// `p1`/`p7` — кечаги / 7 кун олдинги энг арзон нарх. Медианадан 50 %дан ортиқ арзон (шубҳали) таклифлар серверда
/// чиқариб ташланган. Пул — бутун сон (8-банд).
library;

import 'sm_offer.dart' show smTashkentDateKey;

/// Бир қатор (вилоят ёки гуруҳ ҳужжатидан).
class SmPriceRow {
  const SmPriceRow({
    required this.groupId,
    required this.unit,
    required this.price,
    required this.count,
    this.varietyId = '',
    this.regionId = '',
    this.offerId = '',
    this.sellers,
    this.prevPrice,
    this.weekPrice,
    this.districtId = '',
  });

  final String groupId;
  final String varietyId;
  final String regionId;
  final String unit;
  final int price;
  final int count;
  final String offerId;

  /// Турли сотувчилар сони (`s`); эски ҳужжатда йўқ — `null` (сотувчи бўйича «маълумот кам» текширилмайди).
  final int? sellers;

  /// Кечаги энг арзон нарх (`p1`); йўқ — кеча бу қатор бўлмаган.
  final int? prevPrice;

  /// 7 кун олдинги энг арзон нарх (`p7`).
  final int? weekPrice;

  /// Энг арзон таклиф сотувчисининг тумани (`d`, эга 2026-12-17 «Гурландан» белгиси); йўқ — '' (тахмин йўқ).
  final String districtId;

  /// Бузуқ қатор (майдон йўқ/нотўғри тур) — `null` (ташланади; эски/янги схема билан йиқилмайди, 26-банд).
  static SmPriceRow? fromMap(Object? raw, {String groupId = '', String regionId = ''}) {
    if (raw is! Map) return null;
    String str(Object? v) => v is String ? v.trim() : '';
    int? posInt(Object? v) => v is int && v > 0 ? v : null;
    final g = str(raw['g']).isNotEmpty ? str(raw['g']) : groupId;
    final r = str(raw['r']).isNotEmpty ? str(raw['r']) : regionId;
    final u = str(raw['u']);
    final p = posInt(raw['p']);
    final n = posInt(raw['n']);
    if (g.isEmpty || u.isEmpty || p == null || n == null) return null;
    return SmPriceRow(
      groupId: g,
      varietyId: str(raw['v']),
      regionId: r,
      unit: u,
      price: p,
      count: n,
      offerId: str(raw['id']),
      sellers: posInt(raw['s']),
      prevPrice: posInt(raw['p1']),
      weekPrice: posInt(raw['p7']),
      districtId: str(raw['d']),
    );
  }

  /// Кечагидан арзонлашган фоиз (пастга яхлитланган — камайишни ошириб кўрсатмайди); арзонлашмаган — `null`.
  int? get dropPercent => smDropPercent(price, prevPrice);
}

/// `(before − now) × 100 / before`, пастга яхлитланган; 1 %дан кам ёки арзонлашмаган — `null`.
int? smDropPercent(int now, int? before) {
  if (before == null || before <= 0 || now <= 0 || now >= before) return null;
  final pct = (before - now) * 100 ~/ before;
  return pct >= 1 ? pct : null;
}

/// Вилоят ёки гуруҳ индекси ҳужжати.
class SmPriceIndex {
  const SmPriceIndex({
    required this.id,
    required this.day,
    required this.rows,
    this.lowDataBelow = 2,
    this.minSellers = 2,
  });

  /// Вилоят id (вилоят ҳужжати) ёки гуруҳ id (гуруҳ ҳужжати).
  final String id;

  /// Тошкент санаси (YYYY-MM-DD) — қайси кун ҳолати.
  final String day;
  final List<SmPriceRow> rows;

  /// Шундан кам таклиф — «маълумот кам» (сервер созламаси).
  final int lowDataBelow;

  /// Шундан кам турли сотувчи — «маълумот кам» (сервер созламаси `minSellers`; ҳужжатда йўқ — 2).
  final int minSellers;

  /// «Маълумот кам»: таклифлар [lowDataBelow] дан кам (айнан тенги — етарли) ЁКИ турли сотувчилар [minSellers] дан кам
  /// (эга 2026-12-14: «битта сотувчидан келган қатор ҳам маълумот кам» — бундай қатор серверда текширилмайди, битта
  /// сотувчининг 2 та таклифи хато нархни «Бугун арзонлашди»га чиқармасин; `s` йўқ эски ҳужжат — фақат таклифлар
  /// сони). Эга 2026-12-14 (Q10): бундай қатор ФАҚАТ «Бугун арзонлашди»да йўқ ([smPriceDrops]); бошқа жойда
  /// («Вилоятларда нарх», [smPriceByRegion]) белги билан қолади.
  bool isLowData(SmPriceRow r) => r.count < lowDataBelow || (r.sellers != null && r.sellers! < minSellers);

  /// Бугунги ёки кечаги ҳисоб (Тошкент санаси; тунги ҳисобгача кечагиси энг янгиси). Эскиси (ҳисоб тўхтаган:
  /// `settings/sm_price_index.enabled=false` ёки хато) кўрсатилмайди — «Бугун арзонлашди» эски маълумот бўлмасин.
  bool isFreshAt(DateTime now) =>
      day.isNotEmpty && day.compareTo(smTashkentDateKey(now.subtract(const Duration(days: 1)))) >= 0;

  /// [region] = true — `sm_price_index/{id}`; false — `sm_price_index_groups/{id}`.
  static SmPriceIndex? fromMap(String id, Map<String, dynamic>? d, {required bool region}) {
    if (d == null) return null;
    final raw = d['rows'];
    final rows = <SmPriceRow>[
      if (raw is List)
        for (final x in raw)
          if (SmPriceRow.fromMap(x, groupId: region ? '' : id, regionId: region ? id : '') case final r?) r,
    ];
    final low = d['lowDataBelow'];
    final minS = d['minSellers'];
    return SmPriceIndex(
      id: id,
      day: d['day'] is String ? d['day'] as String : '',
      rows: List.unmodifiable(rows),
      lowDataBelow: low is int && low >= 1 ? low : 2,
      minSellers: minS is int && minS >= 2 ? minS : 2,
    );
  }
}

/// «Бугун арзонлашди» (канвас BubblePrice 2): гуруҳнинг умумий қаторлари (барча навлар), кечагидан камида 1 %
/// арзонлашганлари; энг кўп арзонлашгани биринчи, тенгда гуруҳ id (барқарор). [limit] тагача.
/// Маълумоти кам қатор ([SmPriceIndex.isLowData]) бу рўйхатда ЙЎҚ (эга 2026-12-14, Q10 «ок»); у фақат шу ердан чиқади —
/// «Вилоятларда нарх»да ([smPriceByRegion]) «маълумот кам» белгиси билан қолади. Бу сузгич ҳам ЛИМИТДАН ОЛДИН.
/// [where] — кўрсатиб бўладиганлари (масалан, номи бор гуруҳ); ЛИМИТДАН ОЛДИН қўлланади: кўрсатилмайдиган қатор
/// кўрсатиладиганини рўйхатдан сиқиб чиқармасин (review app-logic-2).
List<SmPriceRow> smPriceDrops(SmPriceIndex index, {int limit = 5, bool Function(SmPriceRow r)? where}) {
  final list = [
    for (final r in index.rows)
      if (r.varietyId.isEmpty && r.dropPercent != null && !index.isLowData(r) && (where == null || where(r))) r,
  ];
  list.sort((a, b) {
    final byPct = b.dropPercent!.compareTo(a.dropPercent!);
    if (byPct != 0) return byPct;
    final byGroup = a.groupId.compareTo(b.groupId);
    return byGroup != 0 ? byGroup : a.unit.compareTo(b.unit);
  });
  return list.length > limit ? list.sublist(0, limit) : list;
}

/// «Вилоятларда нарх» (канвас BubblePrice 1): гуруҳ ҳужжатидан умумий қаторлар (барча навлар), [unit] бирлигида
/// (берилмаса — энг кўп вилоятда учрайдиган бирлик; тенгда алифбо), арзонидан қимматига; тенгда вилоят id.
/// [preferRegion] (харидор вилояти) — бирлик шу вилоят қаторлари бирликларидан танланади (улар ичида энг кўп
/// учрайдигани): озчиликдаги бирликда сотса ҳам ўз қатори («сиз», босилади) йўқолмасин (review app-logic-4).
/// Бирликлар аралаштирилмайди — кг нархи дона нархи билан солиштирилмайди. Маълумоти кам қаторлар ҳам ҚОЛАДИ (UI нарх
/// ўрнида «маълумот кам» белгисини кўрсатади; эга 2026-12-14, Q10 — улар фақат [smPriceDrops]дан чиқади).
List<SmPriceRow> smPriceByRegion(SmPriceIndex group, {String? unit, String? preferRegion}) {
  final all = [for (final r in group.rows) if (r.varietyId.isEmpty) r];
  if (all.isEmpty) return const [];
  var u = unit;
  if (u == null) {
    final counts = <String, int>{};
    for (final r in all) {
      counts[r.unit] = (counts[r.unit] ?? 0) + 1;
    }
    final mine = {for (final r in all) if (preferRegion != null && r.regionId == preferRegion) r.unit};
    final units = (mine.isNotEmpty ? mine.toList() : counts.keys.toList())
      ..sort((a, b) => counts[b]!.compareTo(counts[a]!) != 0 ? counts[b]!.compareTo(counts[a]!) : a.compareTo(b));
    u = units.first;
  }
  final list = [for (final r in all) if (r.unit == u) r];
  list.sort((a, b) => a.price != b.price ? a.price.compareTo(b.price) : a.regionId.compareTo(b.regionId));
  return list;
}
