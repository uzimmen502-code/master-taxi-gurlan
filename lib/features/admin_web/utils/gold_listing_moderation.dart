// «Эълонлар модерацияси» → «Тилла бозори» таби (эга 2026-12-18, 2-тур D) — соф мантиқ (тестланади).
//
// Ўқиш: `tv_shop_items` `market == 'gold'` + `status` (битта ёки `in`) + `orderBy(createdAt desc)` + курсор — мавжуд
// композит индекс `market ASC, status ASC, createdAt DESC` (сервер линиясидаги firestore.indexes.json; янги индекс ЙЎҚ).
// Ёзиш: ФАҚАТ сервер `adminModerateListing` (audit + сотувчига хабар). Тилла учун сервер ШАРТНОМАСИ
// (.claude/agent_specs/progress_gold_round2_srv.md «CONTRACT», 2026-12-18):
//   approve: pending|rejected → active (аввалгидек) · reject: pending|active → rejected · block: pending|active|rejected|
//   expired|archived|sold → blocked; reject/block учун сабаб МАЖБУРИЙ (1..300, сотувчига айнан кўрсатилади);
//   мақсад ҳолатда — `{ok:true, changed:false}` (идемпотент). Блокдан қайтариш йўқ.
// Админ панели матнлари — кирилл (панель конвенцияси).

import '../../gold_market/domain/gold_market.dart' show kGoldMarketId;
import '../../tv_market/models/tv_shop.dart';
import 'listing_moderation.dart' show listingRejectReasonValid;

/// Бир саҳифада нечта эълон (чексиз ўқиш йўқ — «Яна юклаш» курсор билан).
const kGoldModPageSize = 20;

/// Ҳолат фильтри. Сукут — «Янги ва актив» (эга: янги/текширувдаги ВА актив эълонлар).
enum GoldModFilter {
  fresh('Янги ва актив', ['pending', 'active']),
  pending('Текширувда', ['pending']),
  active('Актив', ['active']),
  rejected('Рад этилган', ['rejected']),
  blocked('Блокланган', ['blocked']),
  sold('Сотилган', ['sold']),
  archived('Архивда', ['archived']);

  const GoldModFilter(this.label, this.statuses);

  final String label;

  /// Сўровдаги `status` қийматлари (1 та — `==`, бир нечта — `in`).
  final List<String> statuses;
}

/// Админ қарори; `name` — callable `decision` қиймати.
enum GoldModDecision { approve, reject, block }

/// Карточкадаги ҳолат белгиси матни. Номаълум — қийматнинг ўзи.
const kGoldModStatusLabels = <String, String>{
  'pending': 'Текширувда',
  'active': 'Актив',
  'rejected': 'Рад этилган',
  'blocked': 'Блокланган',
  'sold': 'Сотилган',
  'archived': 'Архивда',
  'expired': 'Муддати ўтган',
  'deleted': 'Ўчирилган',
};

String goldModStatusLabel(String status) => kGoldModStatusLabels[status] ?? status;

/// Ҳолатга қараб тугмалар (эга 2026-12-18): текширувда — «Тасдиқлаш» / «Рад этиш»; актив — «Рад этиш» / «Блоклаш».
/// Бошқа ҳолатларда амал йўқ (фақат кўриш; рад этилганни тузатиб тасдиқлаш — «Рад этилганлар» табида).
List<GoldModDecision> goldModActionsFor(String status) => switch (status) {
      'pending' => const [GoldModDecision.approve, GoldModDecision.reject],
      'active' => const [GoldModDecision.reject, GoldModDecision.block],
      _ => const [],
    };

/// Муваффақиятли қарордан кейинги ҳолат (сервер жавобида `status` бўлмаса).
String goldModNextStatus(GoldModDecision d) => switch (d) {
      GoldModDecision.approve => 'active',
      GoldModDecision.reject => 'rejected',
      GoldModDecision.block => 'blocked',
    };

/// `adminModerateListing` маълумоти (ШАРТНОМА): reject/block — сабаб (trim) билан; approve — сабабсиз.
Map<String, Object?> goldModPayload({required String id, required GoldModDecision decision, String? reason}) => {
      'collection': 'tv_shop_items',
      'id': id,
      'decision': decision.name,
      if (decision != GoldModDecision.approve) 'reason': (reason ?? '').trim(),
    };

/// Сабаб талаб қилинадими (reject/block) ва тўғрими (1..300).
bool goldModReasonOk(GoldModDecision d, String? reason) =>
    d == GoldModDecision.approve || listingRejectReasonValid(reason);

/// Бир саҳифа натижаси. [cursor] — охирги ҳужжат (кейинги саҳифа учун); [hasMore] — саҳифа тўлиқ келди.
class GoldModPage {
  const GoldModPage(this.items, {this.cursor, this.hasMore = false});

  final List<TvShopItem> items;
  final Object? cursor;
  final bool hasMore;
}

/// Фақат тилла эълонлари (сўров ҳам шуни сўрайди — бу ерда иккинчи ҳимоя: бошқа бозор аралашмасин).
bool isGoldModItem(TvShopItem item) => item.market.trim() == kGoldMarketId;

/// Саҳифаларни қўшиш: такрор ID ташланади (қайта юклаш/курсор чегарасида), тартиб — энг янгиси олдин
/// (`createdAt` йўқ — охирида; тенгда — ID).
List<TvShopItem> mergeGoldModPages(List<TvShopItem> current, List<TvShopItem> next) {
  final seen = <String>{};
  final out = <TvShopItem>[
    for (final it in [...current, ...next])
      if (isGoldModItem(it) && seen.add(it.id)) it,
  ];
  out.sort((a, b) {
    final x = a.createdAt;
    final y = b.createdAt;
    if (x == null && y == null) return a.id.compareTo(b.id);
    if (x == null) return 1;
    if (y == null) return -1;
    final c = y.compareTo(x);
    return c != 0 ? c : a.id.compareTo(b.id);
  });
  return out;
}
