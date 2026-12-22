/// FOOD City «Виртуал бозор» (эга 2026-12-22, 1-босқич) — соф ҳисоб (UI'сиз): бозор бўлимлари, гуруҳ картаси нархи ва
/// расми, таклифлар саралаши, «Кейинги» гуруҳ, ақлли белгилар, солиштириш ғолиби, «Аввал олгансиз» тўплами.
/// Фақат БОР (сотиладиган) таклифлар — эга: «тугаганда фақат борлари кўринади».
library;

import 'sm_basket.dart' show SmPastOrder;
import 'sm_offer.dart';
import 'sm_qty.dart';
import 'sm_showcase.dart' show smComparablePrice, smCheapestComparableId, smUniqueCheapest;
import 'sm_taxonomy.dart';

/// «Янги» белгиси муддати (эга 2026-12-22 топшириғи: N танланади — 7 кун).
const int kSmNewDays = 7;

/// Картадаги белгилар чегараси (эга: «энг кўпи 2 та»).
const int kSmMaxBadges = 2;

/// Бозор бўлими: категория + унинг БОР таклифи бор гуруҳлари (таксономия тартибида).
typedef SmBazaarSection = ({SmCategory category, List<SmGroup> groups});

bool _hasStock(Iterable<SmOffer>? offers) => offers != null && offers.any((o) => o.available);

/// Йўналиш (FOOD City = `food`) бўлимлари: бор таклифи йўқ гуруҳ — кўрсатилмайди; гуруҳсиз қолган категория — ҳам.
List<SmBazaarSection> smBazaarSections(SmTaxonomy tx, SmDepartment d, Map<String, List<SmOffer>> offersByGroup) => [
      for (final c in tx.categoriesOf(d))
        if ([for (final g in c.groups) if (_hasStock(offersByGroup[g.id])) g] case final gs when gs.isNotEmpty)
          (category: c, groups: gs),
    ];

/// Гуруҳ картасидаги «X сўмдан/кг»: энг арзон БОР таклифнинг бирлик нархи ([smComparablePrice]: қадоқда — 1 кг/л/дона
/// нархи) ва шу бирлик; бор таклиф йўқ — `null`.
({int price, String unit})? smBazaarGroupPrice(Iterable<SmOffer> offers) {
  SmOffer? best;
  for (final o in offers) {
    if (!o.available) continue;
    if (best == null || smComparablePrice(o) < smComparablePrice(best)) best = o;
  }
  if (best == null) return null;
  return (price: smComparablePrice(best), unit: smOfferPerUnit(best));
}

/// Таклиф бирлик нархининг бирлиги: қадоқда (бирлик нархи ҳисобланса) — `packUnit`, акс ҳолда таклиф бирлиги.
String smOfferPerUnit(SmOffer o) => o.unitPriceOfPack != null ? o.packUnit : o.unit;

/// Гуруҳ картаси расми: гуруҳ расми ([SmGroup.imageSrc]; эски тўлиқ `imageUrl` устун) → категория расми → '' (матнли карта).
String smBazaarCardImage(SmGroup g, SmCategory? category, String bucket) {
  final own = g.imageSrc(bucket);
  if (own.isNotEmpty) return own;
  return category?.imageUrl ?? '';
}

/// Таклифлар экрани саралаши (эга 2026-12-22): Арзони (сукут) / Кўп олинган / Янги / Аввал олгансиз.
enum SmBazaarSort { cheap, popular, newest, boughtBefore }

const kSmBazaarSortKeys = <SmBazaarSort, String>{
  SmBazaarSort.cheap: 'sm_bz_sort_cheap',
  SmBazaarSort.popular: 'sm_bz_sort_popular',
  SmBazaarSort.newest: 'sm_bz_sort_new',
  SmBazaarSort.boughtBefore: 'sm_bz_sort_bought',
};

/// Таклифлар экрани рўйхати: ФАҚАТ бор таклифлар; тенгликда — арзони, кейин id (барқарор тартиб).
/// Кўп олинган — [SmOffer.soldMilli] камайиши; Янги — [SmOffer.createdAt] (йўқ — охирида); Аввал олгансиз — [bought] аввал.
List<SmOffer> smBazaarOffers(Iterable<SmOffer> offers, {SmBazaarSort sort = SmBazaarSort.cheap, Set<String> bought = const {}}) {
  final list = offers.where((o) => o.available).toList();
  int cheap(SmOffer a, SmOffer b) {
    final p = smComparablePrice(a).compareTo(smComparablePrice(b));
    return p != 0 ? p : a.id.compareTo(b.id);
  }

  list.sort((a, b) {
    final r = switch (sort) {
      SmBazaarSort.cheap => 0,
      SmBazaarSort.popular => b.soldMilli.compareTo(a.soldMilli),
      SmBazaarSort.newest => (b.createdAt?.millisecondsSinceEpoch ?? -1).compareTo(a.createdAt?.millisecondsSinceEpoch ?? -1),
      SmBazaarSort.boughtBefore => (bought.contains(a.id) ? 0 : 1).compareTo(bought.contains(b.id) ? 0 : 1),
    };
    return r != 0 ? r : cheap(a, b);
  });
  return list;
}

/// «Кейинги: <гуруҳ> →» (эга 2026-12-22): аввал [SmGroup.pairs] дан биринчи бор таклифлиси, бўлмаса — шу категорияда
/// КЕЙИН турган биринчи бор таклифли гуруҳ; йўқ — `null` (тугма кўрсатилмайди).
SmGroup? smNextGroup(SmTaxonomy tx, SmGroup g, Map<String, List<SmOffer>> offersByGroup) {
  for (final id in g.pairs) {
    final p = tx.group(id);
    if (p != null && p.id != g.id && _hasStock(offersByGroup[p.id])) return p;
  }
  final cat = tx.category(g.categoryId);
  if (cat == null) return null;
  final i = cat.groups.indexWhere((x) => x.id == g.id);
  if (i < 0) return null;
  for (final x in cat.groups.skip(i + 1)) {
    if (_hasStock(offersByGroup[x.id])) return x;
  }
  return null;
}

/// Ақлли белги (эга 2026-12-22) — фақат ҳақиқий маълумотдан.
enum SmBadge { cheapest, boughtBefore, newOffer, farmer }

const kSmBadgeKeys = <SmBadge, String>{
  SmBadge.cheapest: 'sm_bz_badge_cheapest',
  SmBadge.boughtBefore: 'sm_bz_badge_bought',
  SmBadge.newOffer: 'sm_bz_badge_new',
  SmBadge.farmer: 'sm_bz_badge_farmer',
};

/// Таклиф белгилари, устуворлик тартибида, энг кўпи [kSmMaxBadges]: «Энг арзон» ([cheapestId] — [smCheapestComparableId]),
/// «Аввал олгансиз» (буюртмалар тарихи), «Янги» ([SmOffer.createdAt] [newDays] кун ичида), «Деҳқондан» ([farmer]).
List<SmBadge> smOfferBadges(
  SmOffer o, {
  required String? cheapestId,
  required Set<String> bought,
  required bool farmer,
  required DateTime now,
  int newDays = kSmNewDays,
}) {
  final at = o.createdAt;
  return [
    if (cheapestId != null && o.id == cheapestId) SmBadge.cheapest,
    if (bought.contains(o.id)) SmBadge.boughtBefore,
    if (at != null && !at.isAfter(now) && now.difference(at) < Duration(days: newDays)) SmBadge.newOffer,
    if (farmer) SmBadge.farmer,
  ].take(kSmMaxBadges).toList();
}

/// Экрандаги «Энг арзон»: бор таклифлар ичида бирлик нархи аниқ энг кичиги (тенгда — йўқ).
String? smBazaarCheapestId(List<SmOffer> offers) =>
    smCheapestComparableId(offers.where((o) => o.available).toList()..sort((a, b) => smComparablePrice(a).compareTo(smComparablePrice(b))));

/// Солиштириш жадвалида танланган миқдор учун жами (бутун сўм, [smLineTotal]).
int smCompareTotal(SmOffer o, int qtyMilli) => smLineTotal(o.price, qtyMilli);

/// Солиштириш ғолиби (яшил): бирлик нархи ва танланган миқдор жами бўйича АНИҚ энг кичиги (тенгда — `null`).
({String? perUnit, String? total}) smCompareBest(List<SmOffer> offers, Map<String, int> qtyMilli) {
  int qty(SmOffer o) => qtyMilli[o.id] ?? o.minOrderMilli;
  final byUnit = [...offers]..sort((a, b) => smComparablePrice(a).compareTo(smComparablePrice(b)));
  final byTotal = [...offers]..sort((a, b) => smCompareTotal(a, qty(a)).compareTo(smCompareTotal(b, qty(b))));
  return (
    perUnit: smUniqueCheapest(byUnit, smComparablePrice)?.id,
    total: smUniqueCheapest(byTotal, (SmOffer o) => smCompareTotal(o, qty(o)))?.id,
  );
}

/// «Аввал олгансиз»: ўз буюртмаларидаги таклиф id'лари (бекор/рад буюртма ва олиб ташланган қатор — йўқ;
/// [smPastPurchases] қоидаси билан бир хил).
Set<String> smBoughtBeforeIds(Iterable<SmPastOrder> orders) => {
      for (final o in orders)
        if (!o.status.contains('cancel') && o.status != 'rejected')
          for (final l in o.lines)
            if (!l.removed && l.productId.isNotEmpty && l.qtyMilli > 0) l.productId,
    };
