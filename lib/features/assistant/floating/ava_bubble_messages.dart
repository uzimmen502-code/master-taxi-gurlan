import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/service_config_holder.dart';
import '../../../core/utils/formatters.dart' show phoneDigits;
import '../../../repositories/realty_repository.dart';
import '../../home/controllers/home_search_history.dart';
import '../../realty/screens/realty_alerts_screen.dart';
import '../../supermarket/data/sm_lists_repository.dart' show FirestoreSmListsStore;
import '../../supermarket/data/sm_price_index_repository.dart';
import '../../supermarket/data/supermarket_repository.dart'
    show FirebaseSupermarketApi, SupermarketAccessCache, smTaxonomyCachedOrLoad;
import '../../supermarket/domain/sm_basket.dart' show kSmBasketListId;
import '../../supermarket/domain/sm_offer.dart';
import '../../supermarket/domain/sm_price_index.dart';
import '../../supermarket/domain/sm_taxonomy.dart';
import '../../supermarket/screens/supermarket_home_screen.dart' show openSupermarketWith;
import '../../supermarket/supermarket_controller.dart' show smBuyerRegionOf, smOfferInBuyerRegion;
import '../../supermarket/widgets/sm_waitlist.dart' show SmWaitlistService;
import '../../supermarket/widgets/sm_widgets.dart' show smPricePerUnit;
import 'ava_price_tools.dart' show AvaPriceNamesCache, avaPriceGroupLabel;
import 'ava_quick_sheet.dart' show avaRegionNamesLoad;

/// AI пуфакча хабарлари (эга 2026-12-14, пуфакча v2, 4-банд). ФАҚАТ ҲАҚИҚИЙ маълумотдан: маълумот йўқ — хабар йўқ
/// (матн ўйлаб топилмайди, AI ишлатилмайди). Устунлик тартиби — [AvaBubbleMessageKind] тартиби (a → e).
enum AvaBubbleMessageKind {
  /// a) Кўрилмаган мос уй эълонлари (`users/{uid}/realty_matches`, `seen == false`).
  realty,

  /// b) Кутилган маҳсулот яна сотувда (қурилмадаги `sm_waitlist_ids` → `platform_products`).
  waitlist,

  /// c) Харидор вилоятида энг кўп арзонлашган гуруҳ (`sm_price_index/{regionId}`).
  priceDrop,

  /// d) Қидирув тарихидаги сўровга мос гуруҳнинг вилоятдаги энг арзон нархи.
  searchMatch,

  /// e) Ҳафталик сават эслатмаси вақти келди (`users/{uid}/sm_lists/weekly_basket.remindNextAt <= ҳозир`).
  basket,
}

/// Хабар босилганда очиладиган жой.
enum AvaBubbleMessageTarget {
  /// Кўчмас мулк → «Мос эълонлар» ([RealtyAlertsScreen]).
  realtyMatches,

  /// Супермаркет гуруҳи ([AvaBubbleMessage.targetId] — гуруҳ id).
  smGroup,

  /// Супермаркет → ҳафталик сават ([AvaBubbleMessage.targetId] — рўйхат id).
  smBasket,
}

/// Битта хабар: матн кўрсатиш пайтида фойдаланувчи тилида ясалади ([text]); [id] — сессияда такрорламаслик калити.
class AvaBubbleMessage {
  const AvaBubbleMessage({
    required this.kind,
    required this.id,
    required this.target,
    required this.text,
    this.targetId = '',
    this.onActed,
  });

  final AvaBubbleMessageKind kind;
  final String id;
  final AvaBubbleMessageTarget target;
  final String targetId;
  final String Function(BuildContext context) text;

  /// Хабар БОСИЛГАНДА (амалдан мустақил) бир марта чақирилади; `null` — йўқ. Масалан, «Кутган маҳсулотингиз
  /// сотувда» — маҳсулот қурилмадаги кутиш рўйхатидан олиб ташланади (эга 2026-12-14, #3: босилгани кейинги
  /// очилишларда қайта чиқмасин; босилмагани — аввалгидек қайта чиқиши мумкин).
  final Future<void> Function()? onActed;

  @override
  String toString() => 'AvaBubbleMessage($id)';
}

/// Илова сессиясида (жараён умри) босилган хабарлар — шу сессияда қайта кўрсатилмайди (эга 2026-12-14).
abstract final class AvaBubbleSession {
  static final _acted = <String>{};

  static bool acted(String id) => _acted.contains(id);

  static void markActed(String id) => _acted.add(id);

  @visibleForTesting
  static void resetForTest() => _acted.clear();
}

// ─── Совуқ очилиш саломи (эга 2026-12-19, тур v2 9-банд) ─────────────────────

/// Тошкент вақти (UTC+5, қурилма вақт зонасидан қатъи назар) бўйича салом калити: 04:00–10:59 тонг, 11:00–17:59 кун,
/// 18:00–22:59 кеч, 23:00–03:59 тун.
String avaHelloKey(DateTime now) {
  final h = now.toUtc().add(const Duration(hours: 5)).hour;
  if (h >= 4 && h < 11) return 'ava_hello_morning';
  if (h >= 11 && h < 18) return 'ava_hello_day';
  if (h >= 18 && h < 23) return 'ava_hello_evening';
  return 'ava_hello_night';
}

/// Салом сўрови: исм (меҳмон — бўш), бугунги янгиликлар сони (дайжест кэшидан; 0 — «Бугун нима арзон…»), пайти.
@immutable
class AvaHelloRequest {
  const AvaHelloRequest({required this.firstName, required this.news, required this.at});

  final String firstName;
  final int news;
  final DateTime at;
}

/// Салом матни: 1-қатор — соатга қараб, исм билан (меҳмонда исмсиз); 2-қатор — янгилик бор: «Бугун туманингизда
/// {n} та янгилик бор. Кўрасизми ёки бошқа ёрдам керакми?» (батч 153 7-банд, эга 2026-12-20; сон — бугунги туман
/// дайжести кэшидан, «охирги очилишдан бери» эмас: кэшда фақат кунлик йиғинди бор), йўқ — «Бугун нима арзонлигини
/// кўрасизми?».
({String title, String line2}) avaHelloText(String Function(String key) tr, AvaHelloRequest r) {
  final key = avaHelloKey(r.at);
  final name = r.firstName.trim();
  final title = name.isEmpty ? tr('${key}_guest') : tr(key).replaceAll('{name}', name);
  final line2 = avaHelloHasActions(r) ? tr('ava_hello_news_q').replaceAll('{n}', '${r.news}') : tr('ava_hello_cheap');
  return (title: title, line2: line2);
}

/// Саломда [Кўриш] (туман янгиликлари) ва [Бошқа ёрдам] (робот варағи) тугмалари — фақат янгилик сони > 0 бўлса.
bool avaHelloHasActions(AvaHelloRequest r) => r.news > 0;

/// Совуқ очилишдаги робот саломи: бош саҳифа фақат тур ҳам, «Бугун AVA'да» карточкаси ҳам чиқмаган очилишда сўрайди
/// ([request]); пуфакча ([AvaBubbleOverlay]) робот кўринган ва бўш пайтда БИР марта кўрсатади (гап — 6 с). Робот ўчиқ
/// бўлса пуфакча умуман йўқ — салом ҳам йўқ. [ttl] дан эски сўров ташланади (масалан, робот бошқа экранда яширин қолди).
abstract final class AvaBubbleHello {
  static final ValueNotifier<AvaHelloRequest?> pending = ValueNotifier<AvaHelloRequest?>(null);

  static const ttl = Duration(seconds: 60);

  static void request({required String firstName, required int news, DateTime? now}) =>
      pending.value = AvaHelloRequest(firstName: firstName, news: news, at: now ?? DateTime.now());

  /// Кўрсатиш учун олади (навбатдан чиқаради); эскирган — `null`.
  static AvaHelloRequest? take(DateTime now) {
    final r = pending.value;
    pending.value = null;
    if (r == null || now.difference(r.at) > ttl) return null;
    return r;
  }

  @visibleForTesting
  static void resetForTest() => pending.value = null;
}

// ─── Тоза ясовчилар (тармоқсиз; тестланади) ──────────────────────────────────

/// a) «Талабингизга мос {n} та уй топилди»; 0 ва кам — йўқ.
AvaBubbleMessage? avaRealtyMessage(int unseen) {
  if (unseen <= 0) return null;
  return AvaBubbleMessage(
    kind: AvaBubbleMessageKind.realty,
    id: 'realty:$unseen',
    target: AvaBubbleMessageTarget.realtyMatches,
    text: (c) => c.trMsg('ava_msg_realty', params: {'n': '$unseen'}),
  );
}

/// Таклиф номи — Супермаркетдаги таклиф экранидагидек (sm_offer_detail_screen): нав → ном → гуруҳ номи.
String avaOfferTitle(SmOffer o, SmTaxonomy tx, String lang) {
  if (o.varietyNames.isNotEmpty) return o.varietyName(lang);
  if (o.name.isNotEmpty) return o.name;
  return tx.group(o.groupId)?.name(lang) ?? '';
}

/// b) [ids] тартибида (энг янгиси биринчи) ҲОЗИР сотувда бўлганлари ([SmOffer.available]: фаол, намуна эмас, қолдиқ
/// бор) ва харидор вилоятидагилари ([smOfferInBuyerRegion]); номи йўқ ёки гуруҳи таксономияда йўқ — ташланади.
/// [forget] — хабар босилганда шу маҳсулот id си билан чақирилади ([AvaBubbleMessage.onActed]; кутиш рўйхатидан
/// олиб ташлаш, эга 2026-12-14, #3).
List<AvaBubbleMessage> avaWaitlistMessages(
  List<String> ids,
  List<SmOffer> offers,
  SmTaxonomy tx, {
  String buyerRegion = '',
  Future<void> Function(String productId)? forget,
}) {
  final byId = {for (final o in offers) o.id: o};
  final out = <AvaBubbleMessage>[];
  for (final id in ids) {
    final o = byId[id];
    if (o == null || !o.available || !smOfferInBuyerRegion(o, buyerRegion) || tx.group(o.groupId) == null) continue;
    if (avaOfferTitle(o, tx, 'uz_Cyrl').isEmpty) continue;
    out.add(AvaBubbleMessage(
      kind: AvaBubbleMessageKind.waitlist,
      id: 'waitlist:${o.id}',
      target: AvaBubbleMessageTarget.smGroup,
      targetId: o.groupId,
      text: (c) => c.trMsg('ava_msg_waitlist', params: {'name': avaOfferTitle(o, tx, c.contentLang)}),
      onActed: forget == null ? null : () => forget(o.id),
    ));
  }
  return out;
}

/// Индекс бугунгими (Тошкент санаси) — йўқ бўлса кечаги ҳисоб ([SmPriceIndex.isFreshAt] ичида).
bool _isToday(SmPriceIndex index, DateTime now) => index.day.compareTo(smTashkentDateKey(now)) >= 0;

/// c) Энг кўп арзонлашган гуруҳ ([smPriceDrops]: маълумоти кам қатор йўқ; гуруҳ таксономияда бор). Эски индекс
/// ([SmPriceIndex.isFreshAt]) — йўқ. Индекс кечаги бўлса — «кеча» матни (нарх воситаларидагидек).
AvaBubbleMessage? avaPriceDropMessage(SmPriceIndex? index, SmTaxonomy? tx, DateTime now) {
  if (index == null || tx == null || !index.isFreshAt(now)) return null;
  final rows = smPriceDrops(index, limit: 1, where: (r) => tx.group(r.groupId) != null);
  if (rows.isEmpty) return null;
  final r = rows.first;
  final key = _isToday(index, now) ? 'ava_msg_drop' : 'ava_msg_drop_yesterday';
  return AvaBubbleMessage(
    kind: AvaBubbleMessageKind.priceDrop,
    id: 'drop:${r.groupId}:${index.day}',
    target: AvaBubbleMessageTarget.smGroup,
    targetId: r.groupId,
    text: (c) => c.trMsg(key, params: {
      'group': avaPriceGroupLabel(tx, r.groupId, c.contentLang) ?? '',
      'pct': '${r.dropPercent}',
      'price': smPricePerUnit(c, r.price, r.unit),
    }),
  );
}

/// Сўров гуруҳ номига мосми (иккаласи [HomeSearchHistory.normalize] қилинган): тенг; сўров (≥ 3 белги) ном ичида
/// («картош» → «картошка»); ёки ном сўровдаги бутун сўз/ибора («арзон пиёз» → «пиёз»).
bool avaQueryMatchesName(String queryNorm, String nameNorm) {
  if (queryNorm.length < 2 || nameNorm.length < 2) return false;
  if (queryNorm == nameNorm) return true;
  if (queryNorm.length >= 3 && nameNorm.contains(queryNorm)) return true;
  return ' $queryNorm '.contains(' $nameNorm ');
}

/// d) Энг янги сўровдан бошлаб: вилоят индексида (умумий қатор, маълумоти етарли, гуруҳ таксономияда бор) номи
/// (3 тилдан бири) сўровга мос гуруҳ. Аниқ мослик олдин, кейин арзони. Биринчи мос сўров ва унинг қатори; йўқ — `null`.
({String query, SmPriceRow row})? avaSearchMatch(List<String> history, SmPriceIndex? index, SmTaxonomy? tx, DateTime now) {
  if (history.isEmpty || index == null || tx == null || !index.isFreshAt(now)) return null;
  final rows = [
    for (final r in index.rows)
      if (r.varietyId.isEmpty && !index.isLowData(r) && tx.group(r.groupId) != null) r,
  ];
  if (rows.isEmpty) return null;
  final names = <String, List<String>>{
    for (final r in rows)
      r.groupId: [
        for (final n in tx.group(r.groupId)!.names.values)
          if (n.trim().isNotEmpty) HomeSearchHistory.normalize(n),
      ],
  };
  for (final q in history) {
    final qn = HomeSearchHistory.normalize(q);
    if (qn.length < HomeSearchHistory.kMinLength) continue;
    SmPriceRow? best;
    var bestExact = false;
    for (final r in rows) {
      final ns = names[r.groupId]!;
      if (!ns.any((n) => avaQueryMatchesName(qn, n))) continue;
      final exact = ns.contains(qn);
      if (best == null || (exact && !bestExact) || (exact == bestExact && r.price < best.price)) {
        best = r;
        bestExact = exact;
      }
    }
    if (best != null) return (query: HomeSearchHistory.clean(q), row: best);
  }
  return null;
}

/// d) «Сиз қидирган «{q}» — {region}да энг арзони {price}». Вилоят номи йўқ — хабар йўқ (маълумотсиз матн чиқмайди).
AvaBubbleMessage? avaSearchMatchMessage(({String query, SmPriceRow row})? match, {required String regionName}) {
  final region = regionName.trim();
  if (match == null || region.isEmpty) return null;
  final q = match.query;
  final r = match.row;
  return AvaBubbleMessage(
    kind: AvaBubbleMessageKind.searchMatch,
    id: 'search:${HomeSearchHistory.normalize(q)}:${r.groupId}',
    target: AvaBubbleMessageTarget.smGroup,
    targetId: r.groupId,
    text: (c) => c.trMsg('ava_msg_search', params: {
      'q': q,
      'region': region,
      'price': smPricePerUnit(c, r.price, r.unit),
    }),
  );
}

/// e) Сервер ёзган `remindNextAt` келди ([now] дан кейин эмас); йўқ — хабар йўқ.
AvaBubbleMessage? avaBasketMessage(DateTime? remindNextAt, DateTime now) {
  if (remindNextAt == null || remindNextAt.isAfter(now)) return null;
  return AvaBubbleMessage(
    kind: AvaBubbleMessageKind.basket,
    id: 'basket:${remindNextAt.millisecondsSinceEpoch}',
    target: AvaBubbleMessageTarget.smBasket,
    targetId: kSmBasketListId,
    text: (c) => c.tr('ava_msg_basket'),
  );
}

// ─── Манбалар ────────────────────────────────────────────────────────────────

/// Хабарлар юкловчиси (пуфакча: илова ҳар очилганда БИР марта; [lang] — вилоят номи учун).
typedef AvaBubbleMessagesLoader = Future<List<AvaBubbleMessage>> Function(String lang);

/// Хабар манбалари — МАВЖУД репозиторийлар орқали (4-банд: параллел маълумот қатлами йўқ). Ҳар манба алоҳида: хато
/// ёки [timeout] — фақат логда, бошқалари барибир чиқади (пуфакча тўхтамайди). Ўқишлар (илова очилишига, кирган
/// фойдаланувчи ва ёқиқ пуфакча учун): a) 1 агрегат; b) ёзилган маҳсулот бўлса ≤ 10 ҳужжат (битта `whereIn`);
/// c/d) 1 ҳужжат (вилоят индекси); e) 1 ҳужжат; номлар — таксономия ва `geo_regions` (сессия кеши, 30 дақ).
/// Тинглагич очилмайди.
class AvaBubbleMessageSources {
  const AvaBubbleMessageSources({
    required this.signedIn,
    required this.realtyOpen,
    required this.supermarketOpen,
    required this.unseenRealty,
    required this.waitlistIds,
    required this.forgetWaitlistId,
    required this.loadOffers,
    required this.buyerRegion,
    required this.regionIndex,
    required this.taxonomy,
    required this.regionNames,
    required this.searchHistory,
    required this.basketRemindNextAt,
    this.now = DateTime.now,
    this.timeout = const Duration(seconds: 10),
  });

  /// Илова манбалари.
  static final AvaBubbleMessageSources production = AvaBubbleMessageSources(
    signedIn: _signedIn,
    realtyOpen: () => ServiceConfigHolder.isOpenable('realty'),
    supermarketOpen: () => ServiceConfigHolder.isOpenable('supermarket'),
    unseenRealty: () => RealtyRepository().countUnseenMatches(),
    waitlistIds: () => SmWaitlistService().recent(limit: kAvaWaitlistMax),
    forgetWaitlistId: (id) => SmWaitlistService().remove(id),
    loadOffers: (ids, tx) => FirebaseSupermarketApi.shared.loadOffersByIds(ids, tx),
    buyerRegion: () async => smBuyerRegionOf(await SupermarketAccessCache.get(FirebaseSupermarketApi.shared)),
    regionIndex: FirebaseSmPriceIndexApi.shared.loadRegion,
    taxonomy: () => AvaPriceNamesCache.taxonomy(smTaxonomyCachedOrLoad),
    regionNames: (lang) => AvaPriceNamesCache.regionNames(lang, avaRegionNamesLoad),
    searchHistory: () => HomeSearchHistory().load(),
    basketRemindNextAt: () => FirestoreSmListsStore().remindNextAt(kSmBasketListId),
  );

  final Future<bool> Function() signedIn;
  final bool Function() realtyOpen;
  final bool Function() supermarketOpen;
  final Future<int> Function() unseenRealty;
  final Future<List<String>> Function() waitlistIds;

  /// «Кутилган маҳсулот» хабари босилганда — маҳсулот қурилмадаги кутиш рўйхатидан олиб ташланади (эга 2026-12-14, #3).
  final Future<void> Function(String productId) forgetWaitlistId;
  final Future<List<SmOffer>> Function(List<String> ids, SmTaxonomy taxonomy) loadOffers;
  final Future<String> Function() buyerRegion;
  final Future<SmPriceIndex?> Function(String regionId) regionIndex;
  final Future<SmTaxonomy?> Function() taxonomy;
  final Future<Map<String, String>> Function(String lang) regionNames;
  final Future<List<String>> Function() searchHistory;
  final Future<DateTime?> Function() basketRemindNextAt;
  final DateTime Function() now;
  final Duration timeout;

  /// Рўйхатдан ўтган (телефон сақланган) ВА Firebase'га кирган; хато — `false` (ҳеч нарса ўқилмайди).
  static Future<bool> _signedIn() async {
    final phone = phoneDigits((await SharedPreferences.getInstance()).getString('user_phone') ?? '');
    if (phone.length < 9) return false;
    return FirebaseAuth.instance.currentUser != null;
  }

  Future<T> _safe<T>(String what, Future<T> Function() f, T fallback) async {
    try {
      return await f().timeout(timeout);
    } catch (e) {
      debugPrint('[AvaBubble] MSG_SOURCE_FAILED source=$what: $e');
      return fallback;
    }
  }

  /// Барча хабарлар a → e тартибида. Кирмаган — бўш (ҳеч нарса ўқилмайди).
  Future<List<AvaBubbleMessage>> load(String lang) async {
    final started = DateTime.now();
    if (!await _safe('auth', signedIn, false)) {
      debugPrint('[AvaBubble] messages skipped reason=not_signed_in');
      return const [];
    }
    final now = this.now();
    final sm = supermarketOpen();
    Future<SmTaxonomy?>? taxF;
    Future<SmTaxonomy?> tax() => taxF ??= _safe<SmTaxonomy?>('taxonomy', taxonomy, null);
    final regionF = sm ? _safe('region', buyerRegion, '') : Future.value('');
    final indexF = regionF.then((r) => r.isEmpty
        ? Future<SmPriceIndex?>.value()
        : _safe<SmPriceIndex?>('price_index', () => regionIndex(r), null));

    Future<AvaBubbleMessage?> realty() async {
      if (!realtyOpen()) return null;
      return avaRealtyMessage(await _safe('realty', unseenRealty, 0));
    }

    Future<List<AvaBubbleMessage>> waitlist() async {
      if (!sm) return const [];
      final ids = (await _safe('waitlist_ids', waitlistIds, const <String>[])).take(kAvaWaitlistMax).toList();
      if (ids.isEmpty) return const [];
      final tx = await tax();
      if (tx == null) return const [];
      final offers = await _safe('waitlist_offers', () => loadOffers(ids, tx), const <SmOffer>[]);
      return avaWaitlistMessages(ids, offers, tx, buyerRegion: await regionF, forget: forgetWaitlistId);
    }

    Future<AvaBubbleMessage?> drop() async {
      final index = await indexF;
      if (index == null || smPriceDrops(index, limit: 1).isEmpty) return null;
      return avaPriceDropMessage(index, await tax(), now);
    }

    Future<AvaBubbleMessage?> search() async {
      final history = sm ? await _safe('search_history', searchHistory, const <String>[]) : const <String>[];
      if (history.isEmpty) return null;
      final index = await indexF;
      if (index == null) return null;
      final match = avaSearchMatch(history, index, await tax(), now);
      if (match == null) return null;
      // Вилоят номлари — фақат мос сўров топилганда.
      final region = await regionF;
      final names = await _safe('region_names', () => regionNames(lang), const <String, String>{});
      return avaSearchMatchMessage(match, regionName: names[region] ?? '');
    }

    Future<AvaBubbleMessage?> basket() async {
      if (!sm) return null;
      return avaBasketMessage(await _safe<DateTime?>('basket', basketRemindNextAt, null), now);
    }

    final r = await Future.wait<Object?>([realty(), waitlist(), drop(), search(), basket()]);
    final out = <AvaBubbleMessage>[
      if (r[0] case final AvaBubbleMessage m) m,
      ...r[1]! as List<AvaBubbleMessage>,
      if (r[2] case final AvaBubbleMessage m) m,
      if (r[3] case final AvaBubbleMessage m) m,
      if (r[4] case final AvaBubbleMessage m) m,
    ];
    debugPrint('[AvaBubble] messages loaded count=${out.length} kinds=${out.map((m) => m.kind.name).join(',')} '
        'duration=${DateTime.now().difference(started).inMilliseconds}ms');
    return out;
  }
}

/// «Кутилган маҳсулот» хабари учун энг кўпи шунча охирги ёзилган маҳсулот текширилади (эга 2026-12-14: ≤ 10).
const kAvaWaitlistMax = 10;

/// Хабар босилганда — ўз жойини очади. Модул ёпиқ бўлса (админ туманда ўчирган) — очмайди. [openGroup] — стекдаги
/// мавжуд Супермаркет ҳолатида гуруҳ очувчи ([AvaBubbleController.openerFor]; ўша сават); йўқ — янги Супермаркет
/// (пуфакча белгиси билан — каталог юкланаётганда устида бошқа экран очилса гуруҳ очилмайди, эга 2026-12-14).
Future<void> avaRunBubbleMessage(
  NavigatorState nav,
  AvaBubbleMessage m, {
  Future<void> Function(String groupId)? openGroup,
}) async {
  switch (m.target) {
    case AvaBubbleMessageTarget.realtyMatches:
      if (!ServiceConfigHolder.isOpenable('realty')) return;
      await nav.push(MaterialPageRoute<void>(builder: (_) => const RealtyAlertsScreen()));
    case AvaBubbleMessageTarget.smGroup:
      if (!ServiceConfigHolder.isOpenable('supermarket') || m.targetId.isEmpty) return;
      await (openGroup ?? (id) => openSupermarketWith(nav, initialGroupId: id, initialFromBubble: true))(m.targetId);
    case AvaBubbleMessageTarget.smBasket:
      if (!ServiceConfigHolder.isOpenable('supermarket')) return;
      await openSupermarketWith(nav, initialWeeklyListId: m.targetId);
  }
}
