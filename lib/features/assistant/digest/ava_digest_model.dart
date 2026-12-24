import 'package:flutter/foundation.dart';

import '../../supermarket/domain/sm_price_index.dart';
import '../tour/ava_tour_model.dart' show AvaTourPersona;

/// «Бугун AVA'да» — соф мантиқ (тест учун; эга дизайни 2026-12-15, 8-кундан кейинги спец 2026-12-17).
///
/// Маълумот манбалари — сервер (feat/digest-srv, `docs/digest_sources_2026-12-17.md`):
/// * `district_digest/{districtId}` — туман янгиликлари сони (`news`), `opportunities.jobs`;
/// * `district_digest_meta/national` — мамлакат имкониятлари (`opportunities`);
/// * callable `getMyDigest` — 1-бўлим «Сизни кутаётганлар» (шахсий);
/// * `sm_price_index/{regionId}` ва `sm_price_index_groups/{groupId}` — нархлар (мавжуд индекс).
/// Илова фақат КЎРСАТАДИ (44-банд): сонлар серверда ҳисобланади. Тежов/тушум ҳисоблагичи ЙЎҚ (эга 2026-12-17).

/// Қанча кун «катта карточка» (ҳар очилишда): 1–7 кун (эга 2026-12-17).
const kAvaDigestBigDays = 7;

/// Қайси кўриниш очилади.
enum AvaDigestShow {
  /// Ҳеч нарса (бу очилишда кўрсатилган / бугун кўрсатилган).
  none,

  /// 1–7 кун: катта карточка, ҳар очилишда (сессияда) бир марта.
  big,

  /// 8-кундан: ихчам карточка «Г» (ярим экран), кунига БИР марта.
  compact,
}

/// Фойдаланувчининг нечанчи куни (1 дан). [start] — аккаунт яратилган пайт (рўйхатдан ўтган) ёки илова биринчи
/// очилган пайт (меҳмон, қурилмада). Календар кунлари бўйича (маҳаллий сана): бугун очилган — 1-кун.
int avaDigestDayNumber(DateTime start, DateTime now) {
  final a = DateTime(start.year, start.month, start.day);
  final b = DateTime(now.year, now.month, now.day);
  final days = b.difference(a).inHours ~/ 24; // DST йўқ (Тошкент), лекин соат бўйича — барқарор.
  return days < 0 ? 1 : days + 1;
}

/// Маҳаллий сана калити `YYYY-MM-DD` (кунига бир марта белгиси учун).
String avaDigestDayKey(DateTime now) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${now.year}-${two(now.month)}-${two(now.day)}';
}

/// Кўрсатиш қоидаси (соф): 1–7 кун — ҳар очилишда катта карточка (шу очилишда кўрсатилган бўлса — йўқ);
/// 8-кундан — ихчам карточка кунига бир марта ([lastCompactDay] — охирги кўрсатилган кун калити).
AvaDigestShow avaDigestShowMode({
  required int day,
  required bool shownThisSession,
  required String? lastCompactDay,
  required String today,
}) {
  if (shownThisSession) return AvaDigestShow.none;
  if (day <= kAvaDigestBigDays) return AvaDigestShow.big;
  return lastCompactDay == today ? AvaDigestShow.none : AvaDigestShow.compact;
}

/// Саломлашиш калити — соат бўйича: 04:00–10:59 тонг, 11:00–17:59 кун, қолгани кеч.
String avaDigestGreetingKey(DateTime now) {
  final h = now.hour;
  if (h >= 4 && h < 11) return 'digest_greet_morning';
  if (h >= 11 && h < 18) return 'digest_greet_day';
  return 'digest_greet_evening';
}

// ═══════════════════════════ АМАЛЛАР (қатор босилганда) ═══════════════════════════

/// Қатор/таклиф амали — фақат МАВЖУД экранлар:
/// * `nav` — [AvaNavigator] нишони (`kAvaTargetIds`; дарвоза ва телефон навигаторда текширилади);
/// * `create` — «＋» банди ([AvaCreateAction] номи; бош саҳифанинг ўша йўли, дарвозалари билан);
/// * `work` — Иш панели тури ([WorkChoice] номи: `local`, `intercity`);
/// * `screen` — бош саҳифа очадиган экран (`favorites`, `shop_stats`, `relatives_dates`, `business_map`,
///   `factories`).
@immutable
class AvaDigestAction {
  const AvaDigestAction(this.kind, this.id, [this.params = const {}]);

  const AvaDigestAction.nav(String id, [Map<String, String> params = const {}]) : this('nav', id, params);
  const AvaDigestAction.create(String id) : this('create', id);
  const AvaDigestAction.work(String id) : this('work', id);
  const AvaDigestAction.screen(String id) : this('screen', id);

  final String kind;
  final String id;
  final Map<String, String> params;

  @override
  bool operator ==(Object other) =>
      other is AvaDigestAction && other.kind == kind && other.id == id && mapEquals(other.params, params);

  @override
  int get hashCode => Object.hash(kind, id, Object.hashAll(params.entries.map((e) => '${e.key}=${e.value}')));

  @override
  String toString() => '$kind:$id${params.isEmpty ? '' : params}';
}

// ═══════════════════════════ 1. СИЗНИ КУТАЁТГАНЛАР (getMyDigest) ═══════════════════════════

int? _posInt(Object? v) => v is int && v > 0 ? v : (v is num && v > 0 && v == v.roundToDouble() ? v.toInt() : null);
int _nonNeg(Object? v) => _posInt(v) ?? 0;
String _str(Object? v) => v is String ? v.trim() : '';
Map<String, dynamic> _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : const {};
List<Map<String, dynamic>> _maps(Object? v) => [
      if (v is List)
        for (final x in v)
          if (x is Map) Map<String, dynamic>.from(x),
    ];

@immutable
class AvaFavoriteDrop {
  const AvaFavoriteDrop({required this.collection, required this.itemId, required this.oldPrice, required this.newPrice});
  final String collection;
  final String itemId;
  final int oldPrice;
  final int newPrice;
}

@immutable
class AvaSearchHit {
  const AvaSearchHit(this.term, this.count);
  final String term;
  final int count;
}

@immutable
class AvaParcel {
  const AvaParcel({
    required this.orderId,
    required this.incoming,
    required this.status,
    this.fromRegion = '',
    this.fromDistrict = '',
    this.toRegion = '',
    this.toDistrict = '',
  });
  final String orderId;
  final bool incoming;
  final String status;
  final String fromRegion;
  final String fromDistrict;
  final String toRegion;
  final String toDistrict;
}

/// S5 робот банди (`getMyDigest.family.items`, сервер family_robot.js): `bd` — қариндош туғилган куни (ном, код,
/// неча кун), `cer` — маросим (хабар, тур, сарлавҳа, таъзия — [calm]). Бузуқ банд ташланади.
@immutable
class AvaFamilyItem {
  const AvaFamilyItem({
    required this.kind,
    required this.key,
    required this.daysLeft,
    this.name = '',
    this.code = '',
    this.messageId = '',
    this.type = '',
    this.title = '',
    this.calm = false,
    this.basket = false,
  });
  final String kind;
  final String key;
  final int daysLeft;
  final String name;
  final String code;
  final String messageId;
  final String type;
  final String title;
  final bool calm;
  final bool basket;

  static AvaFamilyItem? fromMap(Map<String, dynamic> m) {
    final k = _str(m['k']);
    final key = _str(m['key']);
    final d = m['daysLeft'];
    if (key.isEmpty || d is! int || d < 0) return null;
    if (k == 'bd') {
      return AvaFamilyItem(kind: k, key: key, daysLeft: d, name: _str(m['name']), code: _str(m['code']), basket: m['basket'] == true);
    }
    if (k == 'cer' && _str(m['messageId']).isNotEmpty) {
      return AvaFamilyItem(
          kind: k, key: key, daysLeft: d, messageId: _str(m['messageId']), type: _str(m['type']), title: _str(m['title']), calm: m['calm'] == true);
    }
    return null;
  }
}

@immutable
class AvaBirthday {
  const AvaBirthday(this.personId, this.daysLeft);
  final String personId;
  final int daysLeft;
}

/// `getMyDigest` жавоби. `enabled == false` (сервер босқичи OFF) — илова 1-бўлимни кўрсатмайди.
/// [viewsTotal] — эга 2026-12-17: `waiting.views.total` (эски серверда йўқ → фақат «бугун»).
@immutable
class AvaDigestPersonal {
  const AvaDigestPersonal({
    this.enabled = false,
    this.favoriteDrops = const [],
    this.searches = const [],
    this.viewsToday = 0,
    this.viewsTotal,
    this.parcels = const [],
    this.birthdays = const [],
    this.family = const [],
  });

  static const off = AvaDigestPersonal();

  final bool enabled;
  final List<AvaFavoriteDrop> favoriteDrops;
  final List<AvaSearchHit> searches;
  final int viewsToday;
  final int? viewsTotal;
  final List<AvaParcel> parcels;
  final List<AvaBirthday> birthdays;

  /// S5 робот бандлари (эски серверда йўқ — бўш). Бор бўлса эски [birthdays] қаторлари кўрсатилмайди (спец §9.3).
  final List<AvaFamilyItem> family;

  /// Бузуқ/эски жавоб йиқитмайди (26-банд): нотўғри қатор ташланади.
  static AvaDigestPersonal fromMap(Object? raw) {
    final m = _map(raw);
    if (m['ok'] != true || m['enabled'] != true) return off;
    final w = _map(m['waiting']);
    final drops = <AvaFavoriteDrop>[
      for (final f in _maps(w['favoriteDrops']))
        if (_str(f['itemId']).isNotEmpty && _posInt(f['oldPrice']) != null && _posInt(f['newPrice']) != null &&
            _posInt(f['newPrice'])! < _posInt(f['oldPrice'])!)
          AvaFavoriteDrop(
            collection: _str(f['collection']),
            itemId: _str(f['itemId']),
            oldPrice: _posInt(f['oldPrice'])!,
            newPrice: _posInt(f['newPrice'])!,
          ),
    ];
    final searches = <AvaSearchHit>[
      for (final s in _maps(w['searches']))
        if (_str(s['term']).isNotEmpty && _posInt(s['count']) != null) AvaSearchHit(_str(s['term']), _posInt(s['count'])!),
    ];
    final views = _map(w['views']);
    int sum(Object? v) {
      final x = _map(v);
      return _nonNeg(x['shop']) + _nonNeg(x['product']);
    }

    final today = sum(views['today']);
    final total = views['total'] is Map ? sum(views['total']) : null;
    final parcels = <AvaParcel>[
      for (final p in _maps(w['parcels']))
        if (_str(p['orderId']).isNotEmpty && _str(p['status']).isNotEmpty)
          AvaParcel(
            orderId: _str(p['orderId']),
            incoming: p['role'] == 'incoming',
            status: _str(p['status']),
            fromRegion: _str(_map(p['from'])['regionId']),
            fromDistrict: _str(_map(p['from'])['districtId']),
            toRegion: _str(_map(p['to'])['regionId']),
            toDistrict: _str(_map(p['to'])['districtId']),
          ),
    ];
    final birthdays = <AvaBirthday>[
      for (final b in _maps(w['birthdays']))
        if (_str(b['personId']).isNotEmpty && b['daysLeft'] is int && (b['daysLeft'] as int) >= 0)
          AvaBirthday(_str(b['personId']), b['daysLeft'] as int),
    ];
    final family = <AvaFamilyItem>[
      for (final it in _maps(_map(m['family'])['items']))
        if (AvaFamilyItem.fromMap(it) case final f?) f,
    ];
    return AvaDigestPersonal(
      enabled: true,
      family: family,
      favoriteDrops: drops,
      searches: searches,
      viewsToday: today,
      viewsTotal: total != null && total >= today && total > 0 ? total : null,
      parcels: parcels,
      birthdays: birthdays,
    );
  }
}

/// Қатор тури — UI матн калити ва параметрлари шундан.
enum AvaDigestRowKind {
  favoriteDrop,
  search,
  views,
  parcelSent,
  parcelIncoming,
  birthday,

  /// S5 маросим (тўй, йиғин, таъзия …) — робот банди.
  familyEvent,
  news,
  price,
  otherRegion,
  opportunity,
}

/// Бир қатор: [textKey] + [params] (UI таржима қилади), [action] — босилганда.
@immutable
class AvaDigestRow {
  const AvaDigestRow({
    required this.kind,
    required this.textKey,
    this.params = const {},
    required this.action,
    this.id = '',
    this.shortKey = '',
  });
  final AvaDigestRowKind kind;
  final String textKey;
  final Map<String, String> params;
  final AvaDigestAction action;

  /// Барқарор калит (тест ва `ValueKey` учун).
  final String id;

  /// Ихчам «Г» карточкада бир қаторга йиғиладиган қисқа шакл («12 та эълон»; ўша [params]); йўқ — ''.
  final String shortKey;
}

/// Ихчам «Г» карточка (8-кундан; эга маъқуллаган намуна, 2026-12-17): «Сизни кутаётганлар» — энг кўпи 2 қатор;
/// «Ҳудуд янгиликлари» — БИТТА қаторда энг кўпи 2 сон (намунадагидек; 3 таси телефонда сиғмай «…» бўлди — веб
/// текшируви 2026-12-17); «Сиз учун имкониятлар» — БИТТА қаторда энг кўпи 2 сон; нархлар — [kAvaDigestPricesCard] та.
const kAvaDigestCompactWaiting = 2;
const kAvaDigestCompactNews = 2;
const kAvaDigestCompactOpps = 2;

/// 1-бўлим қаторлари (бўш бўлса — бўлим яширилади). [favoriteTitle] — ♥ рўйхатидаги ном (қурилмада бор бўлса);
/// [placeName] — вилоят/туман id → ном (йўқ бўлса — '' ва жўнатма қатори жойсиз матн билан).
/// Кўришлар қатори — фақат сервер `views.today` > 0 берса (дўкон/маҳсулот кўришлари — дўкон статистикасига олиб боради).
List<AvaDigestRow> avaDigestWaitingRows(
  AvaDigestPersonal p, {
  String Function(String collection, String itemId)? favoriteTitle,
  String Function(String regionId, String districtId)? placeName,
}) {
  if (!p.enabled) return const [];
  final rows = <AvaDigestRow>[];
  for (final d in p.favoriteDrops) {
    final name = favoriteTitle?.call(d.collection, d.itemId).trim() ?? '';
    rows.add(AvaDigestRow(
      kind: AvaDigestRowKind.favoriteDrop,
      id: 'fav_${d.itemId}',
      textKey: name.isEmpty ? 'digest_w_fav_drop_plain' : 'digest_w_fav_drop',
      params: {'name': name, 'old': '${d.oldPrice}', 'new': '${d.newPrice}'},
      action: const AvaDigestAction.screen('favorites'),
    ));
  }
  for (final s in p.searches) {
    rows.add(AvaDigestRow(
      kind: AvaDigestRowKind.search,
      id: 'search_${s.term}',
      textKey: 'digest_w_search',
      params: {'term': s.term, 'count': '${s.count}'},
      action: AvaDigestAction.nav('aralash.home', {'query': s.term}),
    ));
  }
  if (p.viewsToday > 0) {
    final total = p.viewsTotal;
    rows.add(AvaDigestRow(
      kind: AvaDigestRowKind.views,
      id: 'views',
      textKey: total == null ? 'digest_w_views_today' : 'digest_w_views_total',
      params: {'today': '${p.viewsToday}', if (total != null) 'total': '$total'},
      action: const AvaDigestAction.screen('shop_stats'),
    ));
  }
  for (final x in p.parcels) {
    final from = placeName?.call(x.fromRegion, x.fromDistrict) ?? '';
    final to = placeName?.call(x.toRegion, x.toDistrict) ?? '';
    final route = from.isNotEmpty && to.isNotEmpty;
    rows.add(AvaDigestRow(
      kind: x.incoming ? AvaDigestRowKind.parcelIncoming : AvaDigestRowKind.parcelSent,
      id: 'parcel_${x.orderId}',
      textKey: '${x.incoming ? 'digest_w_parcel_in' : 'digest_w_parcel_sent'}${route ? '' : '_plain'}',
      params: {'from': from, 'to': to, 'status': x.status},
      action: AvaDigestAction.nav('logistics.order', {'orderId': x.orderId}),
    ));
  }
  for (final f in p.family) {
    final bd = f.kind == 'bd';
    rows.add(AvaDigestRow(
      kind: bd ? AvaDigestRowKind.birthday : AvaDigestRowKind.familyEvent,
      id: 'fam_${f.key}${f.basket ? '_basket' : ''}',
      textKey: bd
          ? (f.daysLeft == 0 ? 'digest_w_fam_bd_today' : 'digest_w_fam_bd')
          : (f.daysLeft == 0 ? 'digest_w_fam_cer_today' : 'digest_w_fam_cer'),
      params: {'name': f.name, 'code': f.code, 'title': f.title, 'days': '${f.daysLeft}'},
      action: bd
          ? const AvaDigestAction.screen('relatives_dates')
          : AvaDigestAction('screen', 'relatives_message', {'messageId': f.messageId}),
    ));
  }
  // Янги робот маълумоти бор — эски туғилган кун қатори такрорланмайди (спец §9.3).
  for (final b in p.family.isEmpty ? p.birthdays : const <AvaBirthday>[]) {
    rows.add(AvaDigestRow(
      kind: AvaDigestRowKind.birthday,
      id: 'bd_${b.personId}',
      textKey: b.daysLeft == 0 ? 'digest_w_birthday_today' : 'digest_w_birthday',
      params: {'days': '${b.daysLeft}'},
      action: const AvaDigestAction.screen('relatives_dates'),
    ));
  }
  return rows;
}

// ═══════════════════════════ 2. ТУМАН ЯНГИЛИКЛАРИ ═══════════════════════════

/// `district_digest/{id}` ва `district_digest_meta/national` — фақат сони > 0 калитлар (сервер шундай ёзади;
/// илова ҳам 0 ва бузуқ қийматни ташлайди). Ҳужжат йўқ — бўш (янгилик йўқ).
@immutable
class AvaDigestCounts {
  const AvaDigestCounts({this.news = const {}, this.opportunities = const {}});
  static const empty = AvaDigestCounts();

  final Map<String, int> news;
  final Map<String, int> opportunities;

  static Map<String, int> _counts(Object? raw, List<String> keys) => {
        for (final k in keys)
          if (_posInt(_map(raw)[k]) case final int n) k: n,
      };

  static AvaDigestCounts fromMap(Object? raw) {
    final m = _map(raw);
    return AvaDigestCounts(
      news: _counts(m['news'], kAvaDigestNewsKeys),
      opportunities: _counts(m['opportunities'], kAvaDigestOpportunityKeys),
    );
  }

  Map<String, dynamic> toJson() => {'news': news, 'opportunities': opportunities};
}

/// Сервер `NEWS_KEYS` (daily_digest.js) — шу тартибда кўрсатилади (эга спецификацияси тартиби).
const kAvaDigestNewsKeys = <String>['ads', 'jobs', 'businesses', 'products', 'priceDrops', 'services'];

/// Илова кўрсатадиган имкониятлар — фақат сервер САНАЙДИГАНЛАР (туман: jobs; мамлакат: қолгани). Сервердаги
/// `noCapital`, `intercity`, `tickets`, `partners` — манбаси йўқ (UNKNOWN): сон қатори ЙЎҚ; шаҳарлараро, чипта ва
/// сармоясиз савдо фақат «Кун имконияти»да, бизнес ҳамкорлар яширин (эга 2026-12-17 — CONFIRMED).
const kAvaDigestOpportunityKeys = <String>['jobs', 'transport', 'suppliers', 'factories', 'wholesale'];

const _kNewsActions = <String, AvaDigestAction>{
  'ads': AvaDigestAction.nav('jobs.home', {'kind': 'ad'}),
  'jobs': AvaDigestAction.nav('vacancies.home'),
  'businesses': AvaDigestAction.screen('business_map'),
  'products': AvaDigestAction.nav('aralash.home'),
  'priceDrops': AvaDigestAction.nav('aralash.home'),
  'services': AvaDigestAction.nav('jobs.home', {'kind': 'service'}),
};

/// 2-бўлим қаторлари: сони > 0 бўлганлари, сервер тартибида.
List<AvaDigestRow> avaDigestNewsRows(AvaDigestCounts district) => [
      for (final k in kAvaDigestNewsKeys)
        if ((district.news[k] ?? 0) > 0)
          AvaDigestRow(
            kind: AvaDigestRowKind.news,
            id: 'news_$k',
            textKey: 'digest_n_$k',
            shortKey: 'digest_cn_$k',
            params: {'count': '${district.news[k]}'},
            action: _kNewsActions[k]!,
          ),
    ];

// ═══════════════════════════ 5. СИЗ УЧУН ИМКОНИЯТЛАР ═══════════════════════════

/// Қизиқиш бўйича тартиб (PROPOSED, эга ўзгартириши мумкин). Қизиқиш йўқ ёки рўйхатда йўқ — эга рўйхати тартиби.
/// Тур v2 (2026-12-19): эски «Ҳайдовчи / курьер» → «Автомобилимдан даромад олиш» ([AvaTourPersona.car]).
const kAvaDigestOpportunityOrder = <AvaTourPersona?, List<String>>{
  null: ['jobs', 'transport', 'suppliers', 'factories', 'wholesale'],
  AvaTourPersona.save: ['wholesale', 'factories', 'suppliers', 'transport', 'jobs'],
  AvaTourPersona.sell: ['suppliers', 'factories', 'wholesale', 'transport', 'jobs'],
  AvaTourPersona.job: ['jobs', 'transport', 'factories', 'suppliers', 'wholesale'],
  AvaTourPersona.car: ['transport', 'jobs', 'wholesale', 'suppliers', 'factories'],
};

/// 5-бўлимда энг кўпи билан.
const kAvaDigestOpportunitiesMax = 3;

const _kOpportunityActions = <String, AvaDigestAction>{
  'jobs': AvaDigestAction.nav('vacancies.home'),
  'transport': AvaDigestAction.nav('yuk_intercity.home'),
  'suppliers': AvaDigestAction.nav('wholesale.home'),
  'factories': AvaDigestAction.screen('factories'),
  'wholesale': AvaDigestAction.nav('wholesale.home'),
};

/// 5-бўлим: туман (`jobs`) + мамлакат (қолгани) сонлари; фақат > 0, персона тартибида, [kAvaDigestOpportunitiesMax] та.
List<AvaDigestRow> avaDigestOpportunityRows(AvaDigestCounts district, AvaDigestCounts national, AvaTourPersona? persona) {
  int count(String k) => k == 'jobs' ? (district.opportunities['jobs'] ?? 0) : (national.opportunities[k] ?? 0);
  final order = kAvaDigestOpportunityOrder[persona] ?? kAvaDigestOpportunityOrder[null]!;
  return [
    for (final k in order)
      if (count(k) > 0)
        AvaDigestRow(
          kind: AvaDigestRowKind.opportunity,
          id: 'opp_$k',
          textKey: 'digest_o_$k',
          shortKey: 'digest_co_$k',
          params: {'count': '${count(k)}'},
          action: _kOpportunityActions[k]!,
        ),
  ].take(kAvaDigestOpportunitiesMax).toList();
}

// ═══════════════════════════ 3–4. НАРХЛАР ═══════════════════════════

/// Нарх қатори (кўрсатиш учун): гуруҳ номи UI'да (таксономиядан), [fromViewerDistrict] — «<Туман>дан» белгиси.
@immutable
class AvaDigestPrice {
  const AvaDigestPrice({required this.row, required this.fromViewerDistrict});
  final SmPriceRow row;
  final bool fromViewerDistrict;

  /// Кечагига нисбатан: манфий — арзонлашди (%), мусбат — қимматлашди, 0/`null` — ўзгармаган/маълумот йўқ.
  int? get changePercent {
    final prev = row.prevPrice;
    if (prev == null || prev <= 0) return null;
    if (row.price == prev) return 0;
    final down = smDropPercent(row.price, prev);
    if (down != null) return -down;
    final up = (row.price - prev) * 100 ~/ prev; // пастга яхлитланади — ошишни бўрттирмайди
    return up >= 1 ? up : 0;
  }
}

/// Карточкада ва тўлиқ экранда нечта нарх қатори.
const kAvaDigestPricesCard = 3;
const kAvaDigestPricesFull = 8;

/// 3-бўлим: вилоят индексидан умумий қаторлар (барча навлар), маълумоти етарли, номи бор ([named]). Тартиб
/// (PROPOSED): арзонлашганлар олдин (кўп арзонлашган — биринчи), кейин таклифлари кўп (оммабоп) гуруҳлар; тенгда
/// гуруҳ id. [viewerDistrict] — `d` белгиси учун (энг арзон сотувчи шу туманда — «<Туман>дан»).
List<AvaDigestPrice> avaDigestRegionPrices(
  SmPriceIndex index, {
  required String viewerDistrict,
  bool Function(SmPriceRow r)? named,
  int limit = kAvaDigestPricesFull,
}) {
  final rows = [
    for (final r in index.rows)
      if (r.varietyId.isEmpty && !index.isLowData(r) && (named == null || named(r))) r,
  ];
  rows.sort((a, b) {
    final da = a.dropPercent ?? 0;
    final db = b.dropPercent ?? 0;
    if (da != db) return db.compareTo(da);
    if (a.count != b.count) return b.count.compareTo(a.count);
    final g = a.groupId.compareTo(b.groupId);
    return g != 0 ? g : a.unit.compareTo(b.unit);
  });
  return [
    for (final r in rows.take(limit))
      AvaDigestPrice(row: r, fromViewerDistrict: viewerDistrict.isNotEmpty && r.districtId == viewerDistrict),
  ];
}

/// 4-бўлим қатори: ўз вилоятидаги нарх ва бошқа вилоятлардаги энг арзони (фақат маълумот — харидор фақат ўз
/// вилоятидан буюртма беради).
@immutable
class AvaDigestOtherRegion {
  const AvaDigestOtherRegion({required this.groupId, required this.unit, required this.ownPrice, required this.other});
  final String groupId;
  final String unit;
  final int ownPrice;
  final SmPriceRow other;
}

/// Гуруҳ ҳужжатидан: ўз вилояти бирлигида бошқа вилоятлардаги энг арзон (маълумоти етарли) — фақат ўзиникидан
/// АРЗОН бўлса (PROPOSED: қиммат бўлса кўрсатиш маъносиз). Йўқ — `null`.
AvaDigestOtherRegion? avaDigestOtherRegion(SmPriceIndex group, {required String ownRegion, required SmPriceRow own}) {
  SmPriceRow? best;
  for (final r in group.rows) {
    if (r.varietyId.isNotEmpty || r.unit != own.unit || r.regionId.isEmpty || r.regionId == ownRegion) continue;
    if (group.isLowData(r)) continue;
    if (best == null || r.price < best.price || (r.price == best.price && r.regionId.compareTo(best.regionId) < 0)) {
      best = r;
    }
  }
  if (best == null || best.price >= own.price) return null;
  return AvaDigestOtherRegion(groupId: group.id, unit: own.unit, ownPrice: own.price, other: best);
}

// ═══════════════════════════ 6. КУН ИМКОНИЯТИ ═══════════════════════════

/// Таклиф (эга 2026-12-17 — CONFIRMED матнлар). [textKey] — `digest_offer_<id>`.
@immutable
class AvaDigestOffer {
  const AvaDigestOffer(this.id, this.action);
  final String id;
  final AvaDigestAction action;
  String get textKey => 'digest_offer_$id';
}

/// Аёллар рўйхати (тартиб — эга).
const kAvaDigestWomenOffers = <AvaDigestOffer>[
  AvaDigestOffer('w1', AvaDigestAction.create('shopOnline')),
  AvaDigestOffer('w2', AvaDigestAction.create('homeCook')),
  AvaDigestOffer('w3', AvaDigestAction.create('homeCook')),
  AvaDigestOffer('w4', AvaDigestAction.create('service')),
  AvaDigestOffer('w5', AvaDigestAction.create('service')),
  AvaDigestOffer('w6', AvaDigestAction.create('smPartner')),
  AvaDigestOffer('w7', AvaDigestAction.create('tutor')),
  AvaDigestOffer('w8', AvaDigestAction.create('service')),
  AvaDigestOffer('w9', AvaDigestAction.create('video')),
  AvaDigestOffer('w10', AvaDigestAction.nav('vacancies.home')),
];

/// Эркаклар рўйхати (тартиб — эга). 1–3 — машинаси бор ҳар кимга биринчи.
const kAvaDigestMenOffers = <AvaDigestOffer>[
  AvaDigestOffer('m1', AvaDigestAction.work('local')),
  AvaDigestOffer('m2', AvaDigestAction.work('intercity')),
  AvaDigestOffer('m3', AvaDigestAction.create('courier')),
  AvaDigestOffer('m4', AvaDigestAction.create('cargo')),
  AvaDigestOffer('m5', AvaDigestAction.create('service')),
  AvaDigestOffer('m6', AvaDigestAction.create('service')),
  AvaDigestOffer('m7', AvaDigestAction.create('businessMap')),
  AvaDigestOffer('m8', AvaDigestAction.create('smPartner')),
  AvaDigestOffer('m9', AvaDigestAction.create('shopOnline')),
  AvaDigestOffer('m10', AvaDigestAction.nav('wholesale.home')),
];

/// Машинаси борларга биринчи — эркаклар рўйхатининг 1–3 бандлари.
const kAvaDigestCarFirst = 3;

/// Аралаш рўйхат (жинс/ёш номаълум ёки оралиқдан ташқари): аёллар ва эркаклар рўйхати навбатма-навбат
/// (w1, m1, w2, m2 …) — PROPOSED.
List<AvaDigestOffer> get kAvaDigestMixedOffers => [
      for (var i = 0; i < kAvaDigestWomenOffers.length || i < kAvaDigestMenOffers.length; i++) ...[
        if (i < kAvaDigestWomenOffers.length) kAvaDigestWomenOffers[i],
        if (i < kAvaDigestMenOffers.length) kAvaDigestMenOffers[i],
      ],
    ];

/// Фойдаланувчи профилидан (соф): жинс 'male'/'female' (бошқаси — номаълум), ёш (`null` — номаълум), машина.
@immutable
class AvaDigestProfile {
  const AvaDigestProfile({this.gender = '', this.age, this.hasCar = false});
  final String gender;
  final int? age;
  final bool hasCar;
}

/// Таклифлар тартиби (эга 2026-12-17): 18 ёшдан кичик — даромад таклифи ЙЎҚ; машинаси бор — эркаклар 1–3 биринчи;
/// аёл 22–55 — аёллар рўйхати; эркак 18–55 — эркаклар; қолгани (номаълум/оралиқдан ташқари) — аралаш.
/// Такрор банд (машина 1–3 ва асосий рўйхат) бир марта. [available] — модул ёпиқ / нишон йўқ таклиф ташланади.
List<AvaDigestOffer> avaDigestOffersFor(AvaDigestProfile p, {bool Function(AvaDigestOffer o)? available}) {
  final age = p.age;
  if (age != null && age < 18) return const [];
  final List<AvaDigestOffer> base;
  if (p.gender == 'female' && age != null && age >= 22 && age <= 55) {
    base = kAvaDigestWomenOffers;
  } else if (p.gender == 'male' && age != null && age >= 18 && age <= 55) {
    base = kAvaDigestMenOffers;
  } else {
    base = kAvaDigestMixedOffers;
  }
  final out = <AvaDigestOffer>[];
  final seen = <String>{};
  void add(AvaDigestOffer o) {
    if (seen.add(o.id) && (available == null || available(o))) out.add(o);
  }

  if (p.hasCar) kAvaDigestMenOffers.take(kAvaDigestCarFirst).forEach(add);
  base.forEach(add);
  return out;
}

/// Кун таклифи: N-кун — тартибланган рўйхатнинг N-банди; 8-кундан — кунма-кун айланади (ўша формула). Бўш — `null`.
/// 2–7-кунларда «Кун имконияти» — эга хабари ([avaDayTipFor]); бу рўйхат 1-кун ва 8-кундан.
AvaDigestOffer? avaDigestFeaturedOffer(List<AvaDigestOffer> ordered, int day) =>
    ordered.isEmpty ? null : ordered[(day < 1 ? 0 : day - 1) % ordered.length];

// ═══════════════════════════ 6б. КУН ИМКОНИЯТИ: 2–7-КУН (тур v2) ═══════════════════════════

/// Эга хабарлари 2–7-кун (эга 2026-12-19, намуна `MSG` 2…7 ва `car` — машина эгаси хабари, тасдиқланган).
enum AvaDayTip { d2, d3, d4, d5, d6, d7, car }

/// Хабар матни, тугма ёрлиғи ва тугма очадиган МАВЖУД оқим (намуна `MSG.b`).
@immutable
class AvaDayTipSpec {
  const AvaDayTipSpec(this.textKey, this.buttonKey, this.action);
  final String textKey;
  final String buttonKey;
  final AvaDigestAction action;
}

/// * d2 «Қидириш» — бош экран қидирув қатори; d3 «Маҳсулотимни сотиш» — тур ③ амали (бозорга маҳсулот қўшиш);
///   d4 «Хизматимни жойлаш» — ＋ «Хизмат»; d5 «Дўкон очиш» — ＋ «Онлайн дўкон»; d6 «Видео жойлаш» — ＋ «Видео»;
///   d7 «Йўналиш танлаш» — тур якунидаги танлов; car «Иш панели» — ＋ «Ҳайдовчи бўлиш».
const kAvaDayTips = <AvaDayTip, AvaDayTipSpec>{
  AvaDayTip.d2: AvaDayTipSpec('digest_tip_d2', 'digest_tip_d2_btn', AvaDigestAction.screen('search')),
  AvaDayTip.d3: AvaDayTipSpec('digest_tip_d3', 'digest_tip_d3_btn', AvaDigestAction.screen('sell')),
  AvaDayTip.d4: AvaDayTipSpec('digest_tip_d4', 'digest_tip_d4_btn', AvaDigestAction.create('service')),
  AvaDayTip.d5: AvaDayTipSpec('digest_tip_d5', 'digest_tip_d5_btn', AvaDigestAction.create('shopOnline')),
  AvaDayTip.d6: AvaDayTipSpec('digest_tip_d6', 'digest_tip_d6_btn', AvaDigestAction.create('video')),
  AvaDayTip.d7: AvaDayTipSpec('digest_tip_d7', 'digest_tip_d7_btn', AvaDigestAction.screen('tour_choice')),
  AvaDayTip.car: AvaDayTipSpec('digest_tip_car', 'digest_tip_car_btn', AvaDigestAction.work('hub')),
};

/// Тур якунида танланган йўналиш хабари — биринчи (намуна `FIRST`).
const kAvaDayTipFirst = <AvaTourPersona, AvaDayTip>{
  AvaTourPersona.save: AvaDayTip.d2,
  AvaTourPersona.sell: AvaDayTip.d3,
  AvaTourPersona.job: AvaDayTip.d4,
  AvaTourPersona.biz: AvaDayTip.d5,
  AvaTourPersona.car: AvaDayTip.car,
  AvaTourPersona.cust: AvaDayTip.d6,
  AvaTourPersona.ai: AvaDayTip.d7,
};

/// 2–7-кун: 6 кун.
const kAvaDayTipDays = 6;

/// 2–7-кун хабарлари тартиби (намуна `seq()`, эга 2026-12-19): танланган йўналиш хабари биринчи, кейин 2…7; `car` —
/// фақат «Автомобилимдан даромад олиш» танланганда; онлайн дўкони бор ([hasShop]) — 3 ва 5 ўтказилади; ҳайдовчи
/// ([isDriver]) — `car` ўтказилади; 6 тага етмаса — 7 билан тўлдирилади. [available] — тугма оқими шу ҳудудда йўқ
/// хабар ташланади (модул ёпиқ; 7 доим бор).
List<AvaDayTip> avaDayTipSequence({
  AvaTourPersona? interest,
  bool hasShop = false,
  bool isDriver = false,
  bool Function(AvaDayTip tip)? available,
}) {
  final first = interest == null ? null : kAvaDayTipFirst[interest];
  final s = <AvaDayTip>[];
  for (final t in [if (first != null) first, AvaDayTip.d2, AvaDayTip.d3, AvaDayTip.d4, AvaDayTip.d5, AvaDayTip.d6, AvaDayTip.d7, AvaDayTip.car]) {
    if (!s.contains(t)) s.add(t);
  }
  if (interest != AvaTourPersona.car) s.remove(AvaDayTip.car);
  if (hasShop) s.removeWhere((t) => t == AvaDayTip.d3 || t == AvaDayTip.d5);
  if (isDriver) s.remove(AvaDayTip.car);
  if (available != null) s.removeWhere((t) => t != AvaDayTip.d7 && !available(t));
  while (s.length < kAvaDayTipDays) {
    s.add(AvaDayTip.d7);
  }
  return s.take(kAvaDayTipDays).toList();
}

/// N-кун хабари: 2–7-кун — тартибнинг (N − 2)-банди; бошқа кунлар — `null` (ҳозирги «Кун имконияти» қоидаси).
AvaDayTip? avaDayTipFor(int day, List<AvaDayTip> sequence) =>
    day >= 2 && day <= 7 && day - 2 < sequence.length ? sequence[day - 2] : null;
