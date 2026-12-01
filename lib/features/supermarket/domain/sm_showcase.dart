import 'sm_offer.dart';
import 'sm_qty.dart';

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

/// Қолдиқ кам — огоҳлантириш чегараси: 10 та минимал харид миқдоридан кам (PROPOSED, фақат UI белги).
bool smLowStock(SmOffer o) {
  final s = o.stockMilli;
  return o.available && s != null && s < o.minOrderMilli * 10;
}
