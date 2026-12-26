import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/service_config_holder.dart';
import '../../../core/utils/formatters.dart' show canonicalPhoneId, phoneDigits;
import '../../../repositories/realty_repository.dart';
import '../../home/controllers/home_search_history.dart';
import '../../realty/screens/realty_alerts_screen.dart';
import '../../relatives/data/family_messages_api.dart' show FirebaseFamilyMessagesApi;
import '../../relatives/screens/relatives_screen.dart';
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
import '../digest/ava_digest_hub.dart' show runAvaDigestAction;
import '../digest/ava_digest_model.dart' show AvaDigestAction, AvaFamilyItem;
import '../digest/ava_digest_repository.dart' show AvaDigestRepository;
import 'ava_price_tools.dart' show AvaPriceNamesCache, avaPriceGroupLabel;
import 'ava_quick_sheet.dart' show avaRegionNamesLoad;

/// AI пуфакча хабарлари (эга 2026-12-14, пуфакча v2, 4-банд). ФАҚАТ ҲАҚИҚИЙ маълумотдан: маълумот йўқ — хабар йўқ
/// (матн ўйлаб топилмайди, AI ишлатилмайди). Устунлик тартиби — [AvaBubbleMessageKind] тартиби (a → e).
enum AvaBubbleMessageKind {
  /// S5 робот (эга 2026-12-24 «иловани очганида ҳам Робот хабари бўлсин»): ўқилмаган оилавий хабарлар ёки бугунги
  /// робот банди («Бугун AVA'да» кэшидан — янги ўқишсиз). Энг юқори устунлик.
  family,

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

  /// f) Илова имконияти (эга 2026-12-26): ҳали очилмаган ёки унутилган бўлим — қурилмадаги ҳисобдан
  /// (`tips/ava_tips.dart`; сервер чақируви ЙЎҚ). Энг паст устунлик; ФАҚАТ бош экранда кўрсатилади.
  tip,
}

/// Хабар босилганда очиладиган жой.
enum AvaBubbleMessageTarget {
  /// Кўчмас мулк → «Мос эълонлар» ([RealtyAlertsScreen]).
  realtyMatches,

  /// Супермаркет гуруҳи ([AvaBubbleMessage.targetId] — гуруҳ id).
  smGroup,

  /// Супермаркет → ҳафталик сават ([AvaBubbleMessage.targetId] — рўйхат id).
  smBasket,

  /// «Қариндошларим» → «Оилавий хабарлар» ([AvaBubbleMessage.targetId] — хабар id ёки бўш).
  familyMessages,

  /// «Қариндошларим» бош экрани (туғилган кун банди).
  relatives,

  /// [AvaBubbleMessage.action] — мавжуд амал йўли ([runAvaDigestAction]: навигатор ёки бош саҳифа йўллари;
  /// дарвоза ва телефон текшируви ўша ерда).
  action,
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
    this.action,
    this.onShown,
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

  /// [AvaBubbleMessageTarget.action] учун амал; бошқа нишонларда `null`.
  final AvaDigestAction? action;

  /// Хабар балони КЎРСАТИЛГАНДА бир марта чақирилади (масалан, имконият хабари «кўрсатилди» деб қурилмага
  /// белгиланади — қайта чиқмаслиги учун); `null` — йўқ. Хато — фақат логда.
  final Future<void> Function()? onShown;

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

/// Салом тури (эга 2026-12-23): кунинг биринчи очилиши — тўлиқ салом; шу куни қайта очилганда — тўлиқ салом
/// такрорланмайди: охирги очилишдан бери янгилик қўшилган бўлса «Сиз йўқлигингизда {n} та янгилик бор», бўлмаса
/// қисқа «Яна кўришганимиздан хурсандман! 👋».
enum AvaHelloKind { full, since, again }

/// Салом сўрови: исм (меҳмон — бўш), бугунги янгиликлар сони (дайжест кэшидан; 0 — «Бугун нима арзон…»), пайти;
/// [kind]/[since] — [avaHelloPlan] қарори (эга 2026-12-23; [since] — охирги очилишдан бери қўшилган янгиликлар).
@immutable
class AvaHelloRequest {
  const AvaHelloRequest({
    required this.firstName,
    required this.news,
    required this.at,
    this.kind = AvaHelloKind.full,
    this.since = 0,
  });

  final String firstName;
  final int news;
  final DateTime at;
  final AvaHelloKind kind;
  final int since;
}

/// Салом матни: [AvaHelloKind.full] — 1-қатор соатга қараб, исм билан (меҳмонда исмсиз); 2-қатор — янгилик бор:
/// «Туманингизда {n} та янгилик бор. Кўрасизми?» (эга 2026-12-23; сон — бугунги туман дайжести кэшидан), йўқ —
/// «Бугун нима арзонлигини кўрасизми?». [AvaHelloKind.since] / [AvaHelloKind.again] — битта қатор (2-қатор бўш).
/// [emphasis] — 2-қаторда урғули қисм (сон; эга 2026-12-23), йўқ — бўш.
({String title, String line2, String emphasis}) avaHelloText(String Function(String key) tr, AvaHelloRequest r) {
  switch (r.kind) {
    case AvaHelloKind.since:
      return (title: tr('ava_hello_since').replaceAll('{n}', '${r.since}'), line2: '', emphasis: '');
    case AvaHelloKind.again:
      return (title: tr('ava_hello_again'), line2: '', emphasis: '');
    case AvaHelloKind.full:
      final key = avaHelloKey(r.at);
      final name = r.firstName.trim();
      final title = name.isEmpty ? tr('${key}_guest') : tr(key).replaceAll('{name}', name);
      final news = avaHelloHasActions(r);
      final line2 = news ? tr('ava_hello_news_q').replaceAll('{n}', '${r.news}') : tr('ava_hello_cheap');
      return (title: title, line2: line2, emphasis: news ? '${r.news}' : '');
  }
}

/// Саломда [Кўриш] (туман янгиликлари) ва [Кейин] (ёпиш) тугмалари (эга 2026-12-23): тўлиқ саломда янгилик сони > 0,
/// «Сиз йўқлигингизда…» саломида — доим (қўшилган сон > 0).
bool avaHelloHasActions(AvaHelloRequest r) => switch (r.kind) {
      AvaHelloKind.full => r.news > 0,
      AvaHelloKind.since => r.since > 0,
      AvaHelloKind.again => false,
    };

/// [Нима истайсиз?] (робот варағи) — шу куни қайта очилгандаги иккала салом шаклида (эга 2026-12-23, «ўрта йўл»).
bool avaHelloHasWhat(AvaHelloRequest r) => r.kind != AvaHelloKind.full;

/// 5 та робот амали белгиси (сотиш, олиш, эълон, хизмат, «Менга иш керак») — фақат кунинг биринчи саломида.
bool avaHelloHasModes(AvaHelloRequest r) => r.kind == AvaHelloKind.full;

/// Шу куни қайта очилиш қарори (эга 2026-12-23; тоза, тестланади). [today] — Тошкент санаси (`YYYY-MM-DD`,
/// [avaHelloKey] каби UTC+5); [lastDay]/[lastSeenNews] — қурилмадаги охирги ёзув (бузуқ тур — йўқ деб олинади).
/// Бошқа кун ёки ёзув йўқ — тўлиқ салом. Шу кун: қўшилган (ҳозирги − охирги кўрилган) > 0 — «Сиз йўқлигингизда»,
/// акс ҳолда қисқа ибора. Шу кун, лекин охирги сон бузуқ — қисқа ибора (сон ўйлаб топилмайди).
({AvaHelloKind kind, int since}) avaHelloPlan({
  required String today,
  required int newsNow,
  Object? lastDay,
  Object? lastSeenNews,
}) {
  if (lastDay is! String || lastDay != today) return (kind: AvaHelloKind.full, since: 0);
  if (lastSeenNews is! int || lastSeenNews < 0) return (kind: AvaHelloKind.again, since: 0);
  final delta = newsNow - lastSeenNews;
  return delta > 0 ? (kind: AvaHelloKind.since, since: delta) : (kind: AvaHelloKind.again, since: 0);
}

/// Қурилмадаги салом ёзуви (эга 2026-12-23): охирги салом куни (Тошкент) ва ўшанда кўрилган янгиликлар сони. Ҳар
/// совуқ очилиш саломида ўқилади ва янгиланади; хато — тўлиқ салом (ёзилмаса — кейинги очилиш ҳам тўлиқ).
class AvaHelloStore {
  const AvaHelloStore();

  static const kPrefDay = 'ava_hello_seen_day';
  static const kPrefNews = 'ava_hello_seen_news';

  /// Қарор ([avaHelloPlan]) + ёзувни янгилаш ([newsNow] — шу очилишдаги сон).
  Future<({AvaHelloKind kind, int since})> planAndRecord({required int newsNow, DateTime? now}) async {
    final today = smTashkentDateKey(now ?? DateTime.now());
    var plan = (kind: AvaHelloKind.full, since: 0);
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
      plan = avaHelloPlan(today: today, newsNow: newsNow, lastDay: prefs.get(kPrefDay), lastSeenNews: prefs.get(kPrefNews));
    } catch (e) {
      debugPrint('[AvaHello] HELLO_PREFS_READ_FAILED: $e');
    }
    try {
      if (prefs != null) {
        await prefs.setString(kPrefDay, today);
        await prefs.setInt(kPrefNews, newsNow < 0 ? 0 : newsNow);
      }
    } catch (e) {
      debugPrint('[AvaHello] HELLO_PREFS_WRITE_FAILED: $e');
    }
    return plan;
  }
}

/// Совуқ очилишдаги робот саломи: бош саҳифа фақат тур ҳам, «Бугун AVA'да» карточкаси ҳам чиқмаган очилишда сўрайди
/// ([request]); пуфакча ([AvaBubbleOverlay]) робот кўринган ва бўш пайтда БИР марта кўрсатади (гап — 6 с). Робот ўчиқ
/// бўлса пуфакча умуман йўқ — салом ҳам йўқ. [ttl] дан эски сўров ташланади (масалан, робот бошқа экранда яширин қолди).
abstract final class AvaBubbleHello {
  static final ValueNotifier<AvaHelloRequest?> pending = ValueNotifier<AvaHelloRequest?>(null);

  static const ttl = Duration(seconds: 60);

  static void request({
    required String firstName,
    required int news,
    DateTime? now,
    AvaHelloKind kind = AvaHelloKind.full,
    int since = 0,
  }) =>
      pending.value =
          AvaHelloRequest(firstName: firstName, news: news, at: now ?? DateTime.now(), kind: kind, since: since);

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

/// S5: ўқилмаган оилавий хабарлар бўлса — «Оилавий хабарлар: {n} та янги»; бўлмаса бугунги биринчи робот банди
/// (`getMyDigest.family`, қурилма кэшидан). Ҳеч нарса йўқ — null.
AvaBubbleMessage? avaFamilyMessage(int unread, List<AvaFamilyItem> items) {
  if (unread > 0) {
    return AvaBubbleMessage(
      kind: AvaBubbleMessageKind.family,
      id: 'family_unread:$unread',
      target: AvaBubbleMessageTarget.familyMessages,
      text: (c) => c.trMsg('ava_msg_family', params: {'n': '$unread'}),
    );
  }
  if (items.isEmpty) return null;
  final f = items.first;
  final bd = f.kind == 'bd';
  final key = bd
      ? (f.daysLeft == 0 ? 'digest_w_fam_bd_today' : 'digest_w_fam_bd')
      : (f.daysLeft == 0 ? 'digest_w_fam_cer_today' : 'digest_w_fam_cer');
  return AvaBubbleMessage(
    kind: AvaBubbleMessageKind.family,
    id: 'family_robot:${f.key}:${f.daysLeft}',
    target: bd ? AvaBubbleMessageTarget.relatives : AvaBubbleMessageTarget.familyMessages,
    targetId: bd ? '' : f.messageId,
    text: (c) => c.trMsg(key, params: {
      'name': f.name.isNotEmpty ? f.name : (f.code.isNotEmpty ? c.tr('kin_${f.code}') : ''),
      'title': f.title,
      'days': '${f.daysLeft}',
    }),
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
    this.familyOpen,
    this.familyUnread,
    this.familyItems,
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
    familyOpen: () => ServiceConfigHolder.isOpenable('circles'),
    familyUnread: () async {
      final uid = canonicalPhoneId((await SharedPreferences.getInstance()).getString('user_phone') ?? '');
      if (uid.length < 12) return 0;
      return FirebaseFamilyMessagesApi().unreadCount(uid);
    },
    familyItems: () async {
      final uid = canonicalPhoneId((await SharedPreferences.getInstance()).getString('user_phone') ?? '');
      return (await AvaDigestRepository().cachedPersonal(phone: uid)).family;
    },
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

  /// S5 манбалари (null — йўқ): «Қариндошларим» очиқми; ўқилмаган хабарлар (бир сўров, ≤ 10 ёзув); робот бандлари
  /// (дайжест кэшидан — тармоқ йўқ).
  final bool Function()? familyOpen;
  final Future<int> Function()? familyUnread;
  final Future<List<AvaFamilyItem>> Function()? familyItems;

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

    Future<AvaBubbleMessage?> family() async {
      if (familyOpen == null || !familyOpen!()) return null;
      final unread = familyUnread == null ? 0 : await _safe('family_unread', familyUnread!, 0);
      final items = unread > 0 || familyItems == null
          ? const <AvaFamilyItem>[]
          : await _safe('family_items', familyItems!, const <AvaFamilyItem>[]);
      return avaFamilyMessage(unread, items);
    }

    final r = await Future.wait<Object?>([realty(), waitlist(), drop(), search(), basket(), family()]);
    final out = <AvaBubbleMessage>[
      if (r[5] case final AvaBubbleMessage m) m,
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
    case AvaBubbleMessageTarget.familyMessages:
      if (!ServiceConfigHolder.isOpenable('circles')) return;
      await nav.push(MaterialPageRoute<void>(
          builder: (_) => RelativesScreen(openMessages: true, openMessageId: m.targetId.isEmpty ? null : m.targetId)));
    case AvaBubbleMessageTarget.relatives:
      if (!ServiceConfigHolder.isOpenable('circles')) return;
      await nav.push(MaterialPageRoute<void>(builder: (_) => const RelativesScreen()));
    case AvaBubbleMessageTarget.action:
      final a = m.action;
      if (a == null || !nav.mounted) return;
      await runAvaDigestAction(nav.context, a);
  }
}
