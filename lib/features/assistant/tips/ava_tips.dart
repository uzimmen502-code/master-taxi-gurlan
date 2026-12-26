import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../home/widgets/home_dating_section.dart' show datingAgeAllowed;
import '../agent/ava_agent_runtime.dart';
import '../agent/ava_ai_contract.dart' show AvaTarget;
import '../digest/ava_digest_hub.dart' show AvaDigestHub;
import '../digest/ava_digest_model.dart' show AvaDigestAction;
import '../floating/ava_bubble_messages.dart';
import '../guide/ava_guide.dart';
import '../tour/ava_tour_model.dart' show AvaTourPersona;
import 'ava_usage.dart';

// Робот «илова имкониятлари» хабарлари (эга 2026-12-26: «Робот фойдаланувчи иловага кирганида унинг қизиқишлари,
// яшаш ҳудуди, аввалги қидирувлари ва фаолиятига қараб қисқача Илова Имкониятлари ва улардан фойдаланишга мос
// хабарлар бериб турсин»; ечим — эга «маъқул, жорий қил»: хабарлар рўйхати илованинг ИЧИДА, навбат ТЕЛЕФОНДА
// тузилади, сервер бу ишда қатнашмайди — қўшимча Firestore ўқиши ҳам, Cloud Function чақируви ҳам ЙЎҚ).
//
// Манбалар (ҳаммаси қурилмада / илова аллақачон билган ҳолат):
//  * яшаш ҳудуди — бўлим модули шу ҳудудда очиқми ([AvaGuideHub.sectionFor] → `ServiceConfigHolder`);
//  * фаолият — бўлим очилишлари ҳисоби ([AvaUsageStore]; тоифали бозорлар — ҳар бири ўз ҳисоби билан);
//  * қизиқиш — тур якунидаги танлов ([AvaTourPersona], қурилмада);
//  * кўрувчи — бош саҳифа хотирасидаги ҳолат ([AvaDigestHub.viewer]: ҳайдовчилик турлари, ёш) — янги ўқиш йўқ;
//  * қидирувлар — мавжуд «қидирувингизга мос нарх» хабари ([AvaBubbleMessageKind.searchMatch]) ўз ҳолида.
//
// Матнлар: эга тасдиқлаган 55 хабар рўйхати (v2, 2026-12-26 «мақуллайман») — `robot_tip_01` … `robot_tip_55`.
// Рўйхатда йўқ бўлимлар (Аралаш, AVAGRAM, бизнес харитаси, EV, яқинлар, ҳисоб-китоб) — аввалгидек: бўлим
// таништирувининг эга тасдиқлаган савол-сарлавҳаси ([AvaGuideSection.titleKey], 2026-12-20). Тугма — «Кўриш →».

/// Кўрсатилган имконият хабари шунча кун қайта чиқмайди (PROPOSED — эга ўзгартириши мумкин).
const kAvaTipRestDays = 7;

/// Бўлим шунча кун очилмаган бўлса — «унутилган», яна эслатилади (PROPOSED — эга ўзгартириши мумкин).
const kAvaTipForgottenDays = 30;

/// Хабар кимга (рўйхатнинг «audience» устуни).
enum AvaTipAudience {
  /// Ҳаммага.
  all,

  /// Ҳайдовчи БЎЛМАГАНга (ҳеч қайси турда) — «＋ → Ҳайдовчи бўлиш» хабарлари.
  notDriver,

  /// Шаҳарлараро такси ҳайдовчисига.
  driverIntercity,

  /// Маҳаллий такси ҳайдовчисига.
  driverLocal,

  /// Маршрут такси ҳайдовчисига.
  driverMarshrut,

  /// Танишув ёш чегарасидагига (бош саҳифа «Танишув» карточкаси билан БИР қоида — [datingAgeAllowed]).
  dating,
}

/// Кўрувчи ҳақида бош саҳифа ХОТИРАСИДА бор ҳолат (янги ўқиш йўқ). [driverKinds] — ҳайдовчилик турлари
/// (`intercity` / `local` / `marshrut`, `DriverRoles.types`); `null` — НОМАЪЛУМ (роллар ҳали юкланмаган ёки
/// ўқилмаган): ҳайдовчига ҳам, «ҳайдовчи эмас»га ҳам аталган хабарлар чиқмайди (тахмин қилинмайди). [age] — тўлиқ ёш;
/// `null` — номаълум.
@immutable
class AvaTipViewer {
  const AvaTipViewer({this.driverKinds, this.age});

  /// Ҳеч нарса маълум эмас (бош саҳифа уланмаган).
  static const unknown = AvaTipViewer();

  final Set<String>? driverKinds;
  final int? age;
}

/// Хабар шу кўрувчига аталганми (соф).
bool avaTipAudienceMatches(AvaTipAudience audience, AvaTipViewer viewer) {
  final kinds = viewer.driverKinds;
  switch (audience) {
    case AvaTipAudience.all:
      return true;
    case AvaTipAudience.notDriver:
      return kinds != null && kinds.isEmpty;
    case AvaTipAudience.driverIntercity:
      return kinds != null && kinds.contains('intercity');
    case AvaTipAudience.driverLocal:
      return kinds != null && kinds.contains('local');
    case AvaTipAudience.driverMarshrut:
      return kinds != null && kinds.contains('marshrut');
    case AvaTipAudience.dating:
      return datingAgeAllowed(viewer.age);
  }
}

/// Битта хабар. [group] — рўйхатнинг «group» устуни: бир очилишда ҳар гуруҳдан кўпи билан БИТТА хабар.
/// [action] — «Кўриш →» очадиган МАВЖУД йўл (навигатор нишони ёки бош саҳифа йўли — дарвоза ва телефон текшируви
/// ўша ерда). [section] — «аллақачон фойдаланади» қоидаси учун бўлим ҳисоби ([AvaGuideSections], [AvaUsageStore]);
/// `null` — иловада бундай ҳисоб йўқ (танишув, пул ўтказмалари, поезд, авиа) — ҳар доим «очилмаган».
/// [module] — бўлим бир нечта модулга умумий бўлса (6 тоифали бозор — битта `markets` бўлими): дарвоза ҳам,
/// фойдаланиш ҳисоби ҳам шу модул бўйича ([usageKey] — Электроника очилгани бошқа бозорлар хабарини яширмайди).
/// [anyUsage] — хабар бўлимнинг БОШҚА роли ҳақида («Ҳайдовчи бўлинг», ҳайдовчи маслаҳатлари — йўловчи бўлимида
/// туради): «аллақачон фойдаланади» қоидаси қўлланмайди (2026-12-26 тузатиш) — ҳар ҳафта қатнайдиган йўловчига ҳам
/// «Ҳайдовчи бўлиш» айтилади; аудитория, дам олиш ва дарвоза — ўз ҳолида. [homeGated] — нишон очилиши бош саҳифа
/// хотирасидаги ҳолатга боғлиқ (суғурта: сервер босқичи) — бош саҳифа уланмаган бўлса таклиф қилинмайди.
/// [personas] — қайси қизиқишга яқин (фақат ТАРТИБга таъсир қилади).
@immutable
class AvaTipSpec {
  /// Эга рўйхатидаги хабар: [no] — рўйхат рақами (`01` … `55`); матн калити — `robot_tip_<no>`.
  const AvaTipSpec.n(
    this.no,
    this.group,
    this.action, {
    this.section,
    this.module,
    this.audience = AvaTipAudience.all,
    this.anyUsage = false,
    this.homeGated = false,
    this.personas = const {},
  });

  /// Рўйхатда йўқ бўлим хабари (аввалгидек): матн — бўлим таништирувининг савол-сарлавҳаси, гуруҳ — бўлимнинг ўзи.
  const AvaTipSpec.section(String this.section, this.action, [this.personas = const {}])
      : no = '',
        group = section,
        module = null,
        audience = AvaTipAudience.all,
        anyUsage = false,
        homeGated = false;

  /// Рўйхат рақами; бўш — бўлим хабари ([AvaTipSpec.section]).
  final String no;
  final String group;
  final AvaDigestAction action;
  final String? section;
  final String? module;
  final AvaTipAudience audience;
  final bool anyUsage;
  final bool homeGated;
  final Set<AvaTourPersona> personas;

  /// Фойдаланиш ҳисоби калити ([AvaUsageStore], [avaUsageKey]): бўлим; модули бўлса — `<бўлим>:<модул>`;
  /// `null` — иловада бундай ҳисоб йўқ.
  String? get usageKey {
    final s = section;
    return s == null ? null : avaUsageKey(s, module);
  }

  /// Барқарор калит (қурилмадаги «кўрсатилди» белгиси): рўйхат хабари — `tip:n<№>`; бўлим хабари — `tip:<бўлим>`
  /// (аввалги калит — ўзгармаган).
  String get id => no.isEmpty ? 'tip:$group' : 'tip:n$no';

  /// Рўйхат хабарининг матн калити; бўлим хабарида бўш (матн — [avaTipTextKey]).
  String get textKey => no.isEmpty ? '' : 'robot_tip_$no';
}

/// Хабар матни калити: рўйхат хабари — ўз калити; бўлим хабари — таништирув сарлавҳаси. Йўқ — бўш.
String avaTipTextKey(AvaTipSpec t) => t.textKey.isNotEmpty ? t.textKey : (kAvaGuideSections[t.section]?.titleKey ?? '');

const _save = AvaTourPersona.save;
const _sell = AvaTourPersona.sell;
const _job = AvaTourPersona.job;
const _biz = AvaTourPersona.biz;
const _car = AvaTourPersona.car;
const _cust = AvaTourPersona.cust;

// Амаллар — ҳаммаси МАВЖУД кириш йўллари (янги экран йўқ).
const _supermarket = AvaDigestAction.nav('supermarket.home');
// Тоифали бозорлар: `marketId` — таксономиядаги бозор id'си (`kHomeMarketEntries.taxonomyMarketId`).
const _electronics = AvaDigestAction.nav('market.home', {'marketId': 'electronics'});
const _appliances = AvaDigestAction.nav('market.home', {'marketId': 'appliances'});
const _farm = AvaDigestAction.nav('market.home', {'marketId': 'farm'});
const _meat = AvaDigestAction.nav('market.home', {'marketId': 'meat'});
const _livestock = AvaDigestAction.nav('market.home', {'marketId': 'livestock'});
const _auto = AvaDigestAction.nav('market.home', {'marketId': 'auto'});
const _services = AvaDigestAction.nav('jobs.home', {'kind': 'service'});
const _realty = AvaDigestAction.nav('realty.home');
const _gold = AvaDigestAction.nav('gold.view');
const _wholesale = AvaDigestAction.nav('wholesale.home');
const _factories = AvaDigestAction.nav('factories.home');
const _china = AvaDigestAction.nav('china.home');
const _ads = AvaDigestAction.nav('jobs.home', {'kind': 'ad'});
const _vacancies = AvaDigestAction.nav('vacancies.home');
const _tutors = AvaDigestAction.nav('tutors.home');
const _restaurants = AvaDigestAction.nav('restaurants.list');
// Бош саҳифа карточкаларининг ЎЗ йўллари (`home_screen.dart` `_runDigestAction` / `_digestAvailable`).
const _dating = AvaDigestAction.screen('dating');
const _pay = AvaDigestAction.screen('pay');
const _railway = AvaDigestAction.screen('railway');
const _air = AvaDigestAction.screen('air');
const _intercity = AvaDigestAction.nav('intercity.search');
const _localTaxi = AvaDigestAction.nav('local_taxi.home');
const _marshrut = AvaDigestAction.nav('marshrut.home');
const _yukLocal = AvaDigestAction.nav('yuk_local.home');
const _yukIntercity = AvaDigestAction.nav('yuk_intercity.home');
const _insurance = AvaDigestAction.nav('car_insurance.home');
// «＋» → «Ҳайдовчи бўлиш» ва Иш панели йўллари (мавжуд).
const _becomeDriver = AvaDigestAction.create('driver');
const _workIntercity = AvaDigestAction.work('intercity');
const _workLocal = AvaDigestAction.work('local');
const _workMarshrut = AvaDigestAction.work('marshrut');

const _sMarkets = AvaGuideSections.markets;

/// Каталог — тартиби сукут устунлиги. Аввал эга рўйхати (№ 1–55, рўйхат тартибида), кейин рўйхатда йўқ бўлимлар.
/// Қизиқиш ↔ бўлим мослиги — аввалги каталогдагидек (PROPOSED); рўйхатдаги янги бўлимларга (6 бозор, танишув, пул
/// ўтказмалари, поезд, авиа, суғурта) қизиқиш белгиланмаган.
const kAvaTips = <AvaTipSpec>[
  AvaTipSpec.n('01', 'supermarket', _supermarket, section: AvaGuideSections.supermarket, personas: {_save}),
  AvaTipSpec.n('02', 'supermarket', _supermarket, section: AvaGuideSections.supermarket, personas: {_save}),
  AvaTipSpec.n('03', 'supermarket', _supermarket, section: AvaGuideSections.supermarket, personas: {_save}),
  AvaTipSpec.n('04', 'market:electronics', _electronics, section: _sMarkets, module: 'electronics_market'),
  AvaTipSpec.n('05', 'market:electronics', _electronics, section: _sMarkets, module: 'electronics_market'),
  AvaTipSpec.n('06', 'market:appliances', _appliances, section: _sMarkets, module: 'appliances_market'),
  AvaTipSpec.n('07', 'market:farm', _farm, section: _sMarkets, module: 'farm_market'),
  AvaTipSpec.n('08', 'market:farm', _farm, section: _sMarkets, module: 'farm_market'),
  AvaTipSpec.n('09', 'market:meat', _meat, section: _sMarkets, module: 'meat_market'),
  AvaTipSpec.n('10', 'market:livestock', _livestock, section: _sMarkets, module: 'livestock_market'),
  AvaTipSpec.n('11', 'market:livestock', _livestock, section: _sMarkets, module: 'livestock_market'),
  AvaTipSpec.n('12', 'services', _services, section: AvaGuideSections.services, personas: {_job, _cust}),
  AvaTipSpec.n('13', 'services', _services, section: AvaGuideSections.services, personas: {_job, _cust}),
  AvaTipSpec.n('14', 'market:auto', _auto, section: _sMarkets, module: 'auto_market'),
  AvaTipSpec.n('15', 'market:auto', _auto, section: _sMarkets, module: 'auto_market'),
  AvaTipSpec.n('16', 'realty', _realty, section: AvaGuideSections.realty),
  AvaTipSpec.n('17', 'realty', _realty, section: AvaGuideSections.realty),
  AvaTipSpec.n('18', 'gold', _gold, section: AvaGuideSections.gold),
  AvaTipSpec.n('19', 'gold', _gold, section: AvaGuideSections.gold),
  AvaTipSpec.n('20', 'wholesale', _wholesale, section: AvaGuideSections.wholesale, personas: {_save, _biz}),
  AvaTipSpec.n('21', 'factories', _factories, section: AvaGuideSections.factories, personas: {_biz}),
  AvaTipSpec.n('22', 'china', _china, section: AvaGuideSections.china, personas: {_save}),
  AvaTipSpec.n('23', 'ads', _ads, section: AvaGuideSections.ads, personas: {_cust}),
  AvaTipSpec.n('24', 'ads', _ads, section: AvaGuideSections.ads, personas: {_cust}),
  AvaTipSpec.n('25', 'vacancies', _vacancies, section: AvaGuideSections.vacancies, personas: {_job}),
  AvaTipSpec.n('26', 'vacancies', _vacancies, section: AvaGuideSections.vacancies, personas: {_job}),
  AvaTipSpec.n('27', 'tutors', _tutors, section: AvaGuideSections.tutors, personas: {_job}),
  AvaTipSpec.n('28', 'tutors', _tutors, section: AvaGuideSections.tutors, personas: {_job}),
  AvaTipSpec.n('29', 'restaurants', _restaurants, section: AvaGuideSections.restaurants),
  AvaTipSpec.n('30', 'restaurants', _restaurants, section: AvaGuideSections.restaurants),
  AvaTipSpec.n('31', 'dating', _dating, audience: AvaTipAudience.dating),
  AvaTipSpec.n('32', 'dating', _dating, audience: AvaTipAudience.dating),
  AvaTipSpec.n('33', 'pay', _pay),
  AvaTipSpec.n('34', 'pay', _pay),
  AvaTipSpec.n('35', 'intercity', _intercity, section: AvaGuideSections.intercity, personas: {_car}),
  AvaTipSpec.n('36', 'intercity', _intercity, section: AvaGuideSections.intercity, personas: {_car}),
  AvaTipSpec.n('37', 'intercity', _becomeDriver,
      section: AvaGuideSections.intercity, audience: AvaTipAudience.notDriver, anyUsage: true, personas: {_car}),
  AvaTipSpec.n('38', 'intercity', _workIntercity,
      section: AvaGuideSections.intercity, audience: AvaTipAudience.driverIntercity, anyUsage: true, personas: {_car}),
  AvaTipSpec.n('39', 'intercity', _workIntercity,
      section: AvaGuideSections.intercity, audience: AvaTipAudience.driverIntercity, anyUsage: true, personas: {_car}),
  AvaTipSpec.n('40', 'local_taxi', _localTaxi, section: AvaGuideSections.localTaxi, personas: {_car}),
  AvaTipSpec.n('41', 'local_taxi', _localTaxi, section: AvaGuideSections.localTaxi, personas: {_car}),
  AvaTipSpec.n('42', 'local_taxi', _becomeDriver,
      section: AvaGuideSections.localTaxi, audience: AvaTipAudience.notDriver, anyUsage: true, personas: {_car}),
  AvaTipSpec.n('43', 'local_taxi', _workLocal,
      section: AvaGuideSections.localTaxi, audience: AvaTipAudience.driverLocal, anyUsage: true, personas: {_car}),
  AvaTipSpec.n('44', 'marshrut', _marshrut, section: AvaGuideSections.marshrut, personas: {_car}),
  AvaTipSpec.n('45', 'marshrut', _becomeDriver,
      section: AvaGuideSections.marshrut, audience: AvaTipAudience.notDriver, anyUsage: true, personas: {_car}),
  AvaTipSpec.n('46', 'marshrut', _workMarshrut,
      section: AvaGuideSections.marshrut, audience: AvaTipAudience.driverMarshrut, anyUsage: true, personas: {_car}),
  AvaTipSpec.n('47', 'yuk_local', _yukLocal, section: AvaGuideSections.yukLocal, personas: {_car}),
  AvaTipSpec.n('48', 'yuk_local', _yukLocal, section: AvaGuideSections.yukLocal, personas: {_car}),
  AvaTipSpec.n('49', 'yuk_intercity', _yukIntercity, section: AvaGuideSections.yukIntercity, personas: {_car}),
  AvaTipSpec.n('50', 'yuk_intercity', _yukIntercity, section: AvaGuideSections.yukIntercity, personas: {_car}),
  AvaTipSpec.n('51', 'railway', _railway),
  AvaTipSpec.n('52', 'railway', _railway),
  AvaTipSpec.n('53', 'air', _air),
  AvaTipSpec.n('54', 'air', _air),
  // Суғурта: карточка билан бир шарт — модул ВА сервер босқичи (бош саҳифа хотирасида; номаълум — таклиф йўқ).
  AvaTipSpec.n('55', 'insurance', _insurance, section: AvaGuideSections.insurance, homeGated: true),
  // ── Рўйхатда йўқ бўлимлар — аввалгидек (матн: таништирув сарлавҳаси) ──
  AvaTipSpec.section(AvaGuideSections.mixed, AvaDigestAction.nav('aralash.home'), {_save, _sell}),
  AvaTipSpec.section(AvaGuideSections.avagram, AvaDigestAction.nav('tv_market.home'), {_sell, _cust}),
  AvaTipSpec.section(AvaGuideSections.businessMap, AvaDigestAction.screen('business_map'), {_biz}),
  AvaTipSpec.section(AvaGuideSections.ev, AvaDigestAction.nav('ev.map'), {_car}),
  AvaTipSpec.section(AvaGuideSections.relatives, AvaDigestAction.nav('relatives.home')),
  AvaTipSpec.section(AvaGuideSections.wallet, AvaDigestAction.nav('wallet.home')),
];

/// Навбат (соф, аниқ): номзод — амали шу ҳудудда очиладиган ([available]), [viewer]га аталган, охирги
/// [kAvaTipRestDays] кунда кўрсатилмаган ва бўлими ҲАЛИ ОЧИЛМАГАН ёки [kAvaTipForgottenDays] кундан бери очилмаган
/// хабар (ҳисоб — [AvaTipSpec.usageKey] бўйича; ҳисоби йўқ ёки [AvaTipSpec.anyUsage] — ҳар доим «очилмаган»).
/// Бир очилишда ҳар ГУРУҲдан кўпи билан БИТТА: ҳеч кўрсатилмагани → энг аввал кўрсатилгани → рўйхат тартиби.
/// Гуруҳлар тартиби: қизиқишга ([persona]) яқини → ҳеч кўрсатилмагани → ҳеч очилмагани → рўйхат тартиби.
/// [usage] — бўлим очилишлари, [seen] — хабар id → охирги кўрсатилган кун, [today] — [avaTashkentDay].
List<AvaTipSpec> avaTipQueue({
  required Map<String, AvaSectionUse> usage,
  required Map<String, int> seen,
  required int today,
  required bool Function(AvaTipSpec tip) available,
  AvaTipViewer viewer = AvaTipViewer.unknown,
  AvaTourPersona? persona,
  List<AvaTipSpec> catalog = kAvaTips,
}) {
  // Гуруҳнинг рўйхатдаги ўрни — биринчи хабарининг ўрни (номзод бўлмаса ҳам): гуруҳлар тартиби барқарор.
  final groupIndex = <String, int>{};
  final picked = <String, ({AvaTipSpec tip, int interest, int shown, int opened, int last})>{};
  for (var i = 0; i < catalog.length; i++) {
    final t = catalog[i];
    groupIndex.putIfAbsent(t.group, () => i);
    if (!avaTipAudienceMatches(t.audience, viewer)) continue;
    // Бошқа роль хабари ([AvaTipSpec.anyUsage]) — бўлим очилган-очилмаганига қарамайди.
    final key = t.anyUsage ? null : t.usageKey;
    final use = key == null ? null : usage[key];
    final fresh = use == null || use.count <= 0;
    // Қурилма санаси орқага сурилган бўлса (фарқ манфий) — «унутилган» эмас.
    if (!fresh && today - use.lastDay < kAvaTipForgottenDays) continue;
    final s = seen[t.id];
    // Келажакдаги сана (қурилма соати нотўғри бўлган) — кўрсатилмаган деб олинади, акс ҳолда хабар узоқ вақт чиқмасди.
    final last = s == null || s > today ? -1 : s;
    final never = last < 0;
    if (!never && today - last < kAvaTipRestDays) continue;
    if (!available(t)) continue;
    final cur = picked[t.group];
    // Гуруҳ ичида: ҳеч кўрсатилмагани (−1) → энг аввал кўрсатилгани; тенг бўлса рўйхатда аввалгиси қолади.
    if (cur != null && cur.last <= last) continue;
    picked[t.group] = (
      tip: t,
      interest: persona != null && t.personas.contains(persona) ? 0 : 1,
      shown: never ? 0 : 1,
      opened: fresh ? 0 : 1,
      last: last,
    );
  }
  final rows = picked.values.toList()
    ..sort((a, b) {
      for (final d in [a.interest - b.interest, a.shown - b.shown, a.opened - b.opened]) {
        if (d != 0) return d;
      }
      return groupIndex[a.tip.group]! - groupIndex[b.tip.group]!;
    });
  return [for (final r in rows) r.tip];
}

/// Кўрсатилган имконият хабарлари (id → охирги кўрсатилган Тошкент куни) — ФАҚАТ қурилмада.
class AvaTipStore {
  const AvaTipStore();

  static const kKey = 'ava_tips_seen_v1';

  static Map<String, int> decode(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return const {};
      return {
        for (final e in j.entries)
          if (e.key is String && e.value is int) e.key as String: e.value as int,
      };
    } catch (e) {
      debugPrint('[AvaTips] DECODE_FAILED: $e');
      return const {};
    }
  }

  Future<Map<String, int>> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      return decode(p.getString(kKey));
    } catch (e) {
      debugPrint('[AvaTips] PREFS_READ_FAILED: $e');
      return const {};
    }
  }

  /// Хабар кўрсатилди. Каталогда йўқ эски id'лар тозаланади (рўйхат ўсиб кетмайди).
  Future<void> shown(String id, DateTime now) async {
    try {
      final p = await SharedPreferences.getInstance();
      final known = {for (final t in kAvaTips) t.id};
      final m = {
        for (final e in decode(p.getString(kKey)).entries)
          if (known.contains(e.key)) e.key: e.value,
      };
      m[id] = avaTashkentDay(now);
      await p.setString(kKey, jsonEncode(m));
    } catch (e) {
      debugPrint('[AvaTips] PREFS_WRITE_FAILED: $e');
    }
  }
}

/// Хабар шу фойдаланувчига очиладими: матни бор, бўлим модули шу ҳудудда очиқ (бўлими бор хабарда), амал шу ҳудудда
/// мавжуд ([AvaDigestHub.available] — бош саҳифа дарвозалари ва карточкаларининг кўриниш қоидалари) ва навигатор
/// нишонни танийди.
bool avaTipAvailable(AvaTipSpec t) {
  if (avaTipTextKey(t).isEmpty) return false;
  final section = t.section;
  if (section != null && AvaGuideHub.instance.sectionFor(section, moduleId: t.module) == null) return false;
  final a = t.action;
  final gate = AvaDigestHub.available;
  if (gate == null) {
    // Бош саҳифа уланмаган: унинг йўллари (`create` / `work` / `screen`) ишламайди, ҳолатига боғлиқ нишон (суғурта —
    // сервер босқичи) текширилмайди — таклиф қилинмайди. Қолган нишонлар — навигаторнинг ўз дарвозаси билан.
    if (a.kind != 'nav' || t.homeGated) return false;
  } else if (!gate(a)) {
    return false;
  }
  return a.kind != 'nav' || AvaAgentRuntime.navigator.canHandle(AvaTarget(a.id, a.params));
}

/// Ҳайдовчи роллари кутиладиган қадам ва қадамлар сони (жами ≈1,2 с; биринчи хабар 2 с дан кейин — кечикиш йўқ).
const kAvaTipViewerWaitStep = Duration(milliseconds: 100);
const kAvaTipViewerWaitSteps = 12;

/// Кўрувчи — бош саҳифа хотирасидаги ҳолат ([AvaDigestHub.viewer]); янги ўқиш йўқ, серверга ҳеч нарса юборилмайди.
/// Ҳайдовчи роллари бош саҳифада асинхрон юкланади (ўзининг мавжуд ўқиши): ҳали номаълум бўлса — қисқа кутилади;
/// шунда ҳам номаълум — ҳайдовчига оид хабарлар шу очилишда чиқмайди. Меҳмонда роллар ўқилмайди — кутилмайди.
Future<AvaTipViewer> avaTipViewerFromHome() async {
  for (var i = 0;; i++) {
    final v = AvaDigestHub.viewer?.call();
    if (v == null) return AvaTipViewer.unknown;
    final kinds = v.driverKinds;
    if (kinds != null || !v.registered || i >= kAvaTipViewerWaitSteps) {
      return AvaTipViewer(driverKinds: kinds, age: v.profile.age);
    }
    await Future<void>.delayed(kAvaTipViewerWaitStep);
  }
}

/// Имконият хабарлари манбалари (тестда алмаштирилади). Ҳаммаси қурилмада — тармоқ йўқ.
class AvaTipSources {
  const AvaTipSources({
    required this.usage,
    required this.seen,
    required this.markShown,
    required this.persona,
    required this.available,
    required this.now,
    this.viewer = _unknownViewer,
    this.textKey = avaTipTextKey,
    this.catalog = kAvaTips,
  });

  static final production = AvaTipSources(
    usage: const AvaUsageStore().load,
    seen: const AvaTipStore().load,
    markShown: const AvaTipStore().shown,
    persona: () => AvaDigestHub.persona(),
    available: avaTipAvailable,
    now: DateTime.now,
    viewer: avaTipViewerFromHome,
  );

  final Future<Map<String, AvaSectionUse>> Function() usage;
  final Future<Map<String, int>> Function() seen;
  final Future<void> Function(String id, DateTime now) markShown;
  final Future<AvaTourPersona?> Function() persona;
  final bool Function(AvaTipSpec tip) available;
  final DateTime Function() now;

  /// Кўрувчи (аудитория учун); сукут — номаълум.
  final Future<AvaTipViewer> Function() viewer;

  /// Хабарнинг матн калити (сукут — [avaTipTextKey]).
  final String Function(AvaTipSpec tip) textKey;
  final List<AvaTipSpec> catalog;

  static Future<AvaTipViewer> _unknownViewer() async => AvaTipViewer.unknown;

  /// Шу очилиш учун навбат — робот хабарлари ([AvaBubbleMessageKind.tip]). Хато — бўш рўйхат (робот тўхтамайди).
  Future<List<AvaBubbleMessage>> load(String lang) async {
    try {
      final r = await Future.wait<Object?>([usage(), seen(), persona(), viewer()]);
      // Дарвозалар ([available]) кўрувчи кутилгандан КЕЙИН сўралади — бош саҳифа ҳолати энг янгиси.
      final queue = avaTipQueue(
        usage: r[0]! as Map<String, AvaSectionUse>,
        seen: r[1]! as Map<String, int>,
        today: avaTashkentDay(now()),
        available: (t) => textKey(t).isNotEmpty && available(t),
        viewer: r[3]! as AvaTipViewer,
        persona: r[2] as AvaTourPersona?,
        catalog: catalog,
      );
      debugPrint('[AvaTips] queue count=${queue.length} first=${queue.isEmpty ? '-' : queue.first.id}');
      return [
        for (final t in queue)
          AvaBubbleMessage(
            kind: AvaBubbleMessageKind.tip,
            id: t.id,
            target: AvaBubbleMessageTarget.action,
            targetId: t.group,
            action: t.action,
            text: (c) => c.tr(textKey(t)),
            onShown: () => markShown(t.id, now()),
          ),
      ];
    } catch (e) {
      debugPrint('[AvaTips] TIP_QUEUE_FAILED: $e');
      return const [];
    }
  }
}
