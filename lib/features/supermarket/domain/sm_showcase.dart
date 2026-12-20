import '../../../core/utils/catalog_search.dart';
import 'sm_offer.dart';
import 'sm_qty.dart';
import 'sm_taxonomy.dart';

/// «Маҳсулотлар» витринаси (эга 2026-12-01, 1-қадам): мижоз барча таклифларни кўриб, солиштириб, ишонч билан
/// танлайди. Бу файл — соф ҳисоб (UI'сиз): гуруҳ хулосаси, саралаш, нарх янгиланган вақти, тез қўшиш миқдори.

/// Гуруҳ карточкаси учун: кўринадиган таклифлар сони, энг арзон СОТИЛАДИГАН нарх, расм.
class SmGroupSummary {
  const SmGroupSummary({required this.count, required this.cheapest, required this.imageUrl, required this.samplesOnly});

  /// Кўринадиган таклифлар (намуна ва тугаганлар ҳам) — «24 та таклиф».
  final int count;

  /// Фақат сотиладиган таклифдан; йўқ бўлса `null`.
  final int? cheapest;
  final String imageUrl;

  /// Кўринадиганларнинг ҳаммаси намуна — нарх ўрнида «Намуна».
  final bool samplesOnly;

  bool get isEmpty => count == 0;
}

SmGroupSummary smGroupSummary(Iterable<SmOffer> offers) {
  final sorted = smSortOffersAsc(offers);
  final image = sorted.map((o) => o.imageUrl).firstWhere((u) => u.isNotEmpty, orElse: () => '');
  return SmGroupSummary(
    count: sorted.length,
    cheapest: smCheapestActivePrice(sorted),
    imageUrl: image,
    samplesOnly: sorted.isNotEmpty && sorted.every((o) => o.sample),
  );
}

/// Гуруҳ ичидаги тартиб. Сукут — арзони аввал (эга 2026-12-01).
enum SmOfferSort { priceAsc, priceDesc }

/// Витрина рўйхати: [varietyId] `null` — барча навлар. Сотиладиганлар доим аввал (тугаган/намуна — охирида),
/// кейин нарх [sort] бўйича; тенг нархда id (барқарор тартиб).
List<SmOffer> smShowcaseOffers(Iterable<SmOffer> offers, {String? varietyId, SmOfferSort sort = SmOfferSort.priceAsc}) {
  final list = offers.where((o) => o.visible && (varietyId == null || o.varietyId == varietyId)).toList();
  list.sort((a, b) {
    if (a.available != b.available) return a.available ? -1 : 1;
    final byPrice = sort == SmOfferSort.priceAsc ? a.price.compareTo(b.price) : b.price.compareTo(a.price);
    return byPrice != 0 ? byPrice : a.id.compareTo(b.id);
  });
  return list;
}

/// Солиштириш нархи (эга 2026-12-02): қадоқда — бирлик нархи (1 кг / 1 л учун, «5 кг қоп» ва «1 кг» тенг
/// солиштирилсин), акс ҳолда таклиф нархи.
int smComparablePrice(SmOffer o) => o.unitPriceOfPack ?? o.price;

/// Гуруҳни солиштириш рўйхати (эга 2026-12-02): шу гуруҳнинг кўринадиган таклифлари, [varietyId] бўйича (ихтиёрий);
/// сотиладиганлар аввал, кейин АРЗОНИДАН қимматига ([smComparablePrice]); тенгда id. Танланган таклиф алоҳида
/// тепага чиқмайди (эга).
List<SmOffer> smCompareGroupOffers(Iterable<SmOffer> offers, {String? varietyId}) {
  final list = offers.where((o) => o.visible && (varietyId == null || o.varietyId == varietyId)).toList();
  list.sort((a, b) {
    if (a.available != b.available) return a.available ? -1 : 1;
    final byPrice = smComparablePrice(a).compareTo(smComparablePrice(b));
    return byPrice != 0 ? byPrice : a.id.compareTo(b.id);
  });
  return list;
}

/// «энг арзон» қоидаси (бир жойда — Супермаркет солиштириш экрани ва AI пуфакчадаги «Вилоятларда нарх»): арзонидан
/// қимматига тартибланган [ascending] да биринчиси иккинчисидан АНИҚ арзон бўлсагина у; 2 тадан кам ёки биринчи иккитаси
/// тенг — `null` (тенгда биттасини «энг арзон» деб кўрсатиш нотўғри; review tie-cheapest-badge).
T? smUniqueCheapest<T>(List<T> ascending, int Function(T x) price) =>
    ascending.length >= 2 && price(ascending[0]) < price(ascending[1]) ? ascending[0] : null;

/// «энг арзон» белгиси: сотиладиган таклифлар ичида солиштириш нархи энг кичиги (битта); 2 тадан кам бўлса `null`.
String? smCheapestComparableId(List<SmOffer> sorted) =>
    smUniqueCheapest(sorted.where((o) => o.available).toList(), smComparablePrice)?.id;

/// Нарх оралиғи (кўринадиган таклифлар бўйича, намуна ҳам) — сарлавҳа остида «3 000 – 5 000 сўм/кг».
({int min, int max})? smPriceRange(Iterable<SmOffer> offers) {
  int? lo, hi;
  for (final o in offers) {
    if (!o.visible) continue;
    if (lo == null || o.price < lo) lo = o.price;
    if (hi == null || o.price > hi) hi = o.price;
  }
  return lo == null ? null : (min: lo, max: hi!);
}

/// Нарх қачон янгиланган (Тошкент куни бўйича): бугун / кеча / олдинроқ / номаълум.
enum SmPriceAge { today, yesterday, older, unknown }

SmPriceAge smPriceAge(DateTime? updatedAt, DateTime now) {
  if (updatedAt == null) return SmPriceAge.unknown;
  final today = smTashkentDateKey(now);
  final day = smTashkentDateKey(updatedAt);
  if (day == today) return SmPriceAge.today;
  if (day == smTashkentDateKey(now.subtract(const Duration(days: 1)))) return SmPriceAge.yesterday;
  return SmPriceAge.older;
}

/// Тошкент вақти «08:30».
String smTashkentHhMm(DateTime t) {
  final l = t.toUtc().add(const Duration(hours: 5));
  return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

/// Карточкадаги «＋ Саватга»: энг кичик рухсат этилган миқдор (max(қадам, минимум)); қолдиқ етмаса ёки
/// таклиф сотилмаса — `null` (тугма кўрсатилмайди).
int? smQuickAddQty(SmOffer o) {
  if (!o.available) return null;
  final q = o.minOrderMilli;
  if (!smIsValidQty(q, o.stepMilli)) return null;
  final max = o.maxQtyMilli;
  if (max != null && q > max) return null;
  return q;
}

/// Харидорга «Қолди: N» кўрсатиладими (эга 2026-12-03): сотувда ва ҳамкор миқдорни киритган (сервер ҳар буюртмада камайтиради).
bool smStockShown(SmOffer o) {
  final s = o.stockMilli;
  return o.available && s != null && s > 0;
}

/// Қолдиқ кам — огоҳлантириш чегараси: 10 та минимал харид миқдоридан кам (PROPOSED, фақат UI белги).
bool smLowStock(SmOffer o) {
  final s = o.stockMilli;
  return o.available && s != null && s < o.minOrderMilli * 10;
}

/// Аралаш категория (эга 2026-12-01, [SmCategory.mixed]): категориядаги БАРЧА гуруҳ таклифлари битта рўйхатда.
/// [groupId] — гуруҳ чипи (`null` — барчаси); [query] — таклиф номи/нави ва гуруҳ номи/синонимлари бўйича.
/// Тартиб [smShowcaseOffers] билан бир хил (сотиладиганлар аввал, нарх бўйича).
List<SmOffer> smMixedOffers(
  SmCategory category,
  Map<String, List<SmOffer>> offersByGroup, {
  String? groupId,
  String query = '',
  SmOfferSort sort = SmOfferSort.priceAsc,
}) {
  final q = query.trim();
  final all = <SmOffer>[];
  for (final g in category.groups) {
    if (groupId != null && g.id != groupId) continue;
    for (final o in offersByGroup[g.id] ?? const <SmOffer>[]) {
      if (q.isNotEmpty && !CatalogSearch.matches(q, [o.name, ...o.varietyNames.values, ...g.names.values, ...g.synonyms])) {
        continue;
      }
      all.add(o);
    }
  }
  return smShowcaseOffers(all, sort: sort);
}

/// Категория хулосаси (аралаш категория плиткаси): барча гуруҳлар таклифлари бўйича.
SmGroupSummary smCategorySummary(SmCategory category, Map<String, List<SmOffer>> offersByGroup) =>
    smGroupSummary([for (final g in category.groups) ...?offersByGroup[g.id]]);

/// Аралаш категориядаги таклифи бор гуруҳлар (чиплар учун, таксономия тартибида).
List<SmGroup> smGroupsWithOffers(SmCategory category, Map<String, List<SmOffer>> offersByGroup) => [
      for (final g in category.groups)
        if ((offersByGroup[g.id] ?? const <SmOffer>[]).any((o) => o.visible)) g,
    ];

/// Йўналишдаги СОТИБ ОЛСА БЎЛАДИГАН таклифлар сони (бош экран «N та маҳсулот»). Эга 2026-12-03: намуналар (ва
/// тугаганлар) саналмайди; 0 — ёзув кўрсатилмайди.
int smDepartmentOfferCount(SmTaxonomy tx, SmDepartment d, Map<String, List<SmOffer>> offersByGroup) {
  var n = 0;
  for (final c in tx.categoriesOf(d)) {
    for (final g in c.groups) {
      n += (offersByGroup[g.id] ?? const <SmOffer>[]).where((o) => o.available).length;
    }
  }
  return n;
}

/// «Бугунги нархлар» (эга 2026-12-03): ҳар гуруҳдан энг арзон СОТИЛАДИГАН таклиф ([smComparablePrice]; намуна/тугаган эмас),
/// таксономия тартибида (йўналишлар → категориялар → гуруҳлар), [limit] тагача. Сотиладиган таклиф умуман йўқ —
/// намуналар (кўринадиган); улар ҳам йўқ — бўш.
List<({SmGroup group, SmOffer offer})> smTodayPrices(
  SmTaxonomy tx,
  Map<String, List<SmOffer>> offersByGroup, {
  int limit = 10,
}) {
  final real = _cheapestPerGroup(tx, offersByGroup, limit, (o) => o.available);
  if (real.isNotEmpty) return real;
  // Ҳақиқий ҳамкор таклифи ҳали йўқ (2026-12-03 prod: 59 таклифнинг ҳаммаси намуна) — витринадагидек намуналар
  // («Намуна» белгиси, «＋»сиз). Биринчи ҳақиқий таклиф пайдо бўлиши билан фақат ҳақиқийлар.
  return _cheapestPerGroup(tx, offersByGroup, limit, (o) => o.visible && o.sample);
}

/// Йўриқнома ② (эга 2026-12-20, «кўриб қидириш»): таққослаш экранини кўрсатиш учун «Бугунги нархлар» тартибидаги
/// биринчи гуруҳ, унда ≥ 2 таққосланадиган таклиф бор ([smCompareGroupOffers]); йўқ — `null` (тугма кўрсатилмайди).
SmGroup? smGuideCompareGroup(SmTaxonomy tx, Map<String, List<SmOffer>> offersByGroup) {
  for (final item in smTodayPrices(tx, offersByGroup)) {
    if (smCompareGroupOffers(offersByGroup[item.group.id] ?? const <SmOffer>[]).length >= 2) return item.group;
  }
  return null;
}

List<({SmGroup group, SmOffer offer})> _cheapestPerGroup(
  SmTaxonomy tx,
  Map<String, List<SmOffer>> offersByGroup,
  int limit,
  bool Function(SmOffer) take,
) {
  final out = <({SmGroup group, SmOffer offer})>[];
  final seen = <String>{};
  for (final d in tx.departments) {
    for (final c in tx.categoriesOf(d)) {
      for (final g in c.groups) {
        if (!seen.add(g.id)) continue;
        SmOffer? best;
        for (final o in offersByGroup[g.id] ?? const <SmOffer>[]) {
          if (!take(o)) continue;
          if (best == null || smComparablePrice(o) < smComparablePrice(best)) best = o;
        }
        if (best != null) out.add((group: g, offer: best));
        if (out.length >= limit) return out;
      }
    }
  }
  return out;
}