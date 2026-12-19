import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Иловани жонли таништириш (тур) v2 — эга 2026-12-19 («намунани кўрдим, жуда яхши, тасдиқлайман»; намуна
/// `.claude/agent_specs/tour_v2/ava_tour_v2.html`). Аввалги v1 (2026-12-15/17) ўрнига.
///
/// Оқим: ① саломлашиш → ②…⑦ қадамлар (ҳар бирида бир нечта бет; ҳар бетда робот ўша гапга тегишли ҲАҚИҚИЙ экран
/// жойини ёритади) → якун ва «Бугун нимадан бошлаймиз?» танлови (қизиқиш сифатида сақланади). Бошидаги «AVA'дан нима
/// кутасиз?» саволи олиб ташланди. Матнлар олдиндан ёзилган, 3 тилда (намунадан АЙНАН); AI модели чақирилмайди.
/// Бу файл — соф мантиқ (тест учун); кўриниши — `ava_tour_overlay.dart`, бош экранга уланиши — `home_screen.dart`.

/// Бет ёритадиган жой (намунадаги `t:`). Бош экран ([AvaTourConfig.rectOf]) ҳар бирини ҳақиқий виджетдан ўлчайди.
enum AvaTourTarget {
  /// Қидирув қатори.
  search,

  /// «Бозорлар»даги Супермаркет карточкаси.
  supermarket,

  /// «Бозорлар»даги Улгуржи карточкаси.
  wholesale,

  /// «Бозорлар» блоки (бозор карточкалари).
  markets,

  /// «Эълон ва хизматлар» бўлими.
  services,

  /// Шаҳарлараро қатнов карточкаси (йўқ бўлса — «Транспорт ва логистика» бўлими).
  ride,

  /// «Транспорт ва логистика» бўлими.
  transport,

  /// Пастки «＋».
  plus,

  /// Тепа каруселдаги «Реклама бериш» (реклама слайдлари).
  ad,

  /// Тепа каруселнинг ҳамён слайди (шу бетда ушлаб турилади).
  wallet,

  /// Робот (пуфакча жойи).
  robot,
}

/// Қадамлар — ②…⑦ (① саломлашиш алоҳида: [kAvaTourGreetParas]).
enum AvaTourStepId { buy, markets, skills, transport, business, ai }

/// Жумла кўриниши (намуна: `P` — оддий, `.strong` — қалин, `.sub` — кулранг изоҳ, `.sh` — бўлим сарлавҳаси).
enum AvaTourParaStyle { body, strong, sub, heading }

/// Бетдаги махсус блок: ⑥ даги схема ва реклама тарифи жадвали.
enum AvaTourBlock { diagram, tariff }

/// Бетдаги бир жумла ([key] — `assets/lang` калити) ёки блок ([block]).
@immutable
class AvaTourPara {
  const AvaTourPara(this.key, {this.style = AvaTourParaStyle.body, this.robotOnly = false}) : block = null;
  const AvaTourPara.block(AvaTourBlock this.block)
      : key = '',
        style = AvaTourParaStyle.body,
        robotOnly = false;

  final String key;
  final AvaTourParaStyle style;
  final AvaTourBlock? block;

  /// Жумла роботга ишора қилади («мени босинг») — робот ўчиқ бўлса кўрсатилмайди.
  final bool robotOnly;
}

const _s = AvaTourParaStyle.strong;
const _sub = AvaTourParaStyle.sub;
const _h = AvaTourParaStyle.heading;

/// Бир бет: ёритадиган жой ([target]; `null` — ёритишсиз, хиралаштириш ва марказда карточка) ва жумлалар.
@immutable
class AvaTourPage {
  const AvaTourPage(this.target, this.paras);

  final AvaTourTarget? target;
  final List<AvaTourPara> paras;
}

/// «Робот кўрсатади» чипи: ёрлиқ калити ва модул дарвозаси ([module] `null` — доим; акс ҳолда модул туманда/МФЙда
/// кўринса).
@immutable
class AvaTourChip {
  const AvaTourChip(this.labelKey, [this.module]);

  final String labelKey;
  final String? module;
}

/// Қадам: сарлавҳа, амал тугмаси, «Робот кўрсатади» чиплари ва бетлар.
@immutable
class AvaTourStepSpec {
  const AvaTourStepSpec({
    required this.id,
    required this.titleKey,
    required this.pages,
    this.ctaKey,
    this.registeredOnly = false,
    this.chips = const [],
  });

  final AvaTourStepId id;
  final String titleKey;

  /// Амал тугмаси (охирги бетда; мавжуд оқимни очади — [avaTourCtaTarget]); `null` — йўқ.
  final String? ctaKey;

  /// Амал фақат рўйхатдан ўтганга (намуна `reg:true`): меҳмонда тугма ўрнида «Рўйхатдан ўтиш».
  final bool registeredOnly;
  final List<AvaTourChip> chips;
  final List<AvaTourPage> pages;

  AvaTourStepSpec withPages(List<AvaTourPage> pages) => AvaTourStepSpec(
        id: id,
        titleKey: titleKey,
        pages: pages,
        ctaKey: ctaKey,
        registeredOnly: registeredOnly,
        chips: chips,
      );
}

/// ① саломлашиш жумлалари (намуна `STEPS[0]`).
const kAvaTourGreetParas = <AvaTourPara>[
  AvaTourPara('tour_greet_p1'),
  AvaTourPara('tour_greet_p2'),
  AvaTourPara('tour_greet_p3'),
  AvaTourPara('tour_greet_p4'),
  AvaTourPara('tour_greet_p5'),
  AvaTourPara('tour_greet_p6', style: _s),
  AvaTourPara('tour_greet_p7'),
  AvaTourPara('tour_greet_sub', style: _sub, robotOnly: true),
];

List<AvaTourPara> _paras(String prefix, int n, {Map<int, AvaTourParaStyle> styles = const {}, Set<int> robot = const {}}) => [
      for (var i = 1; i <= n; i++)
        AvaTourPara('${prefix}_$i', style: styles[i] ?? AvaTourParaStyle.body, robotOnly: robot.contains(i)),
    ];

/// ②…⑦ — намуна `STEPS[1..6]` тартиби ва матнлари.
final List<AvaTourStepSpec> kAvaTourSteps = [
  AvaTourStepSpec(
    id: AvaTourStepId.buy,
    titleKey: 'tour_buy_title',
    ctaKey: 'tour_buy_cta',
    chips: const [
      AvaTourChip('tour_chip_supermarket', 'supermarket'),
      AvaTourChip('tour_chip_food_city', 'supermarket'),
      AvaTourChip('tour_chip_wholesale', 'wholesale_market'),
      AvaTourChip('tour_chip_search'),
      AvaTourChip('tour_chip_compare'),
    ],
    pages: [
      AvaTourPage(AvaTourTarget.search, _paras('tour_buy_1', 5)),
      AvaTourPage(AvaTourTarget.supermarket, _paras('tour_buy_2', 3)),
      AvaTourPage(AvaTourTarget.wholesale, _paras('tour_buy_3', 4, robot: {2})),
    ],
  ),
  AvaTourStepSpec(
    id: AvaTourStepId.markets,
    titleKey: 'tour_markets_title',
    ctaKey: 'tour_markets_cta',
    registeredOnly: true,
    chips: const [
      AvaTourChip('tour_chip_electronics', 'electronics_market'),
      AvaTourChip('tour_chip_appliances', 'appliances_market'),
      AvaTourChip('tour_chip_farm', 'farm_market'),
      AvaTourChip('tour_chip_meat', 'meat_market'),
      AvaTourChip('tour_chip_livestock', 'livestock_market'),
      AvaTourChip('tour_chip_auto', 'auto_market'),
      AvaTourChip('tour_chip_realty', 'realty'),
      AvaTourChip('tour_chip_gold', 'gold_market'),
      AvaTourChip('tour_chip_wholesale_markets', 'wholesale_market'),
      AvaTourChip('tour_chip_factories', 'business_map'),
    ],
    pages: [
      AvaTourPage(AvaTourTarget.markets, _paras('tour_markets_1', 4, styles: {4: _s})),
      AvaTourPage(AvaTourTarget.markets, _paras('tour_markets_2', 3)),
      AvaTourPage(AvaTourTarget.markets, _paras('tour_markets_3', 4, styles: {3: _s, 4: _sub})),
    ],
  ),
  AvaTourStepSpec(
    id: AvaTourStepId.skills,
    titleKey: 'tour_skills_title',
    ctaKey: 'tour_skills_cta',
    registeredOnly: true,
    chips: const [
      AvaTourChip('tour_chip_services_market', 'jobs'),
      AvaTourChip('tour_chip_ads', 'jobs'),
      AvaTourChip('tour_chip_vacancies', 'jobs'),
      AvaTourChip('tour_chip_tutors', 'tutors'),
      AvaTourChip('tour_chip_home_cooks', 'restaurants'),
      AvaTourChip('tour_chip_restaurants', 'restaurants'),
    ],
    pages: [
      AvaTourPage(AvaTourTarget.services, _paras('tour_skills_1', 5, styles: {2: _s})),
      AvaTourPage(AvaTourTarget.services, _paras('tour_skills_2', 4)),
      AvaTourPage(AvaTourTarget.services, _paras('tour_skills_3', 5, styles: {5: _s})),
    ],
  ),
  AvaTourStepSpec(
    id: AvaTourStepId.transport,
    titleKey: 'tour_transport_title',
    ctaKey: 'tour_transport_cta',
    registeredOnly: true,
    chips: const [
      AvaTourChip('tour_chip_local_taxi', 'local_taxi'),
      AvaTourChip('tour_chip_intercity', 'intercity'),
      AvaTourChip('tour_chip_marshrut', 'marshrut'),
      AvaTourChip('tour_chip_yuk_local', 'yuk_local'),
      AvaTourChip('tour_chip_yuk_intercity', 'yuk_intercity'),
      AvaTourChip('tour_chip_courier', 'courier'),
    ],
    pages: [
      AvaTourPage(AvaTourTarget.ride, _paras('tour_transport_1', 4)),
      AvaTourPage(AvaTourTarget.transport, _paras('tour_transport_2', 6)),
      AvaTourPage(AvaTourTarget.transport, _paras('tour_transport_3', 4, styles: {4: _s})),
    ],
  ),
  AvaTourStepSpec(
    id: AvaTourStepId.business,
    titleKey: 'tour_business_title',
    ctaKey: 'tour_business_cta',
    registeredOnly: true,
    pages: [
      AvaTourPage(null, _paras('tour_business_1', 5, styles: {3: _s})),
      AvaTourPage(null, [
        ..._paras('tour_business_2', 3, styles: {2: _s}),
        const AvaTourPara.block(AvaTourBlock.diagram),
        const AvaTourPara('tour_business_2_4'),
      ]),
      AvaTourPage(AvaTourTarget.plus, _paras('tour_business_3', 4, styles: {1: _s})),
      AvaTourPage(AvaTourTarget.ad, [
        ..._paras('tour_business_4', 4, styles: {1: _h}),
        const AvaTourPara.block(AvaTourBlock.tariff),
        const AvaTourPara('tour_business_4_5', style: _sub),
      ]),
      AvaTourPage(AvaTourTarget.wallet, _paras('tour_business_5', 4, styles: {4: _s})),
    ],
  ),
  AvaTourStepSpec(
    id: AvaTourStepId.ai,
    titleKey: 'tour_ai_title',
    ctaKey: 'tour_ai_cta',
    pages: [
      AvaTourPage(AvaTourTarget.robot, _paras('tour_ai_1', 5, styles: {2: _s})),
      AvaTourPage(AvaTourTarget.robot, _paras('tour_ai_2', 4, styles: {4: _s})),
    ],
  ),
];

/// Якун жумлалари (намуна `FINALE`) ва танлов сарлавҳаси.
const kAvaTourFinaleParas = <AvaTourPara>[
  AvaTourPara('tour_finish_1'),
  AvaTourPara('tour_finish_2'),
  AvaTourPara('tour_finish_3'),
  AvaTourPara('tour_finish_4'),
  AvaTourPara('tour_finish_5', style: _s),
  AvaTourPara('tour_finish_pick', style: _h),
];

/// ⑥ схемаси (Ишлаб чиқарувчи → Сизнинг онлайн дўконингиз → Харидор) ва изоҳи.
const kAvaTourDiagramKeys = <String>['tour_diag_maker', 'tour_diag_shop', 'tour_diag_buyer', 'tour_diag_note'];

/// Реклама тарифи жадвали: сарлавҳа, «жонли тариф», «кунига {price}» ва даражалар (сервер `areaLevels` калитлари).
const kAvaTourTariffTitleKey = 'tour_tariff_title';
const kAvaTourTariffLiveKey = 'tour_tariff_live';
const kAvaTourTariffPerDayKey = 'tour_tariff_per_day';
const kAvaTourTariffLevelKeys = <String, String>{
  'district': 'tour_tariff_district',
  'region': 'tour_tariff_region',
  'republic': 'tour_tariff_republic',
};

/// Тариф жадвалининг бир қатори: даража (`district` / `region` / `republic`) ва форматланган кунлик нарх.
typedef AvaTourTariffRow = ({String level, String price});

/// Тарифдан жадвал қаторлари (соф): фақат сотиладиган даражалар ([levels]) ва нархи > 0, [kAvaTourTariffLevelKeys]
/// тартибида. Бўш — жадвал йўқ (матн жадвалсиз). 9-банд: рақам hardcode қилинмайди — ҳар сафар жонли тарифдан.
List<AvaTourTariffRow> avaTourTariffRows({
  required bool available,
  required List<String> levels,
  required Map<String, int> perDay,
  required String Function(int amount) format,
}) =>
    [
      if (available)
        for (final l in kAvaTourTariffLevelKeys.keys)
          if (levels.contains(l) && (perDay[l] ?? 0) > 0) (level: l, price: format(perDay[l]!)),
    ];

/// Кўринадиган жойлар бўйича қадамлар: нишони йўқ бет ўтказилади (ёритишсиз бет — доим қолади), ҳамма бети ўтган қадам
/// ҳам йўқ. «② 2 / 7» даги N — [avaTourCount].
List<AvaTourStepSpec> buildAvaTourSteps(Set<AvaTourTarget> visible) => [
      for (final s in kAvaTourSteps)
        if (s.pages.where((p) => p.target == null || visible.contains(p.target)).toList() case final pages
            when pages.isNotEmpty)
          s.withPages(pages),
    ];

/// Турдаги қадамлар сони: ① саломлашиш + кўринадиган қадамлар.
int avaTourCount(List<AvaTourStepSpec> steps) => steps.length + 1;

/// Қадам рақами белгиси (① …); 10 дан катта — оддий рақам.
String avaTourCircled(int n) => n >= 1 && n <= 10 ? String.fromCharCode(0x2460 + n - 1) : '$n';

/// Амал ёки танлов очадиган МАВЖУД оқим — тугма→оқим мослиги ШУ ерда ([avaTourCtaTarget], [avaTourChoiceTarget]);
/// бош экран ([HomeScreen]) ҳар бирини «＋»/бош экрандаги ўша йўл ва дарвоза билан очади.
enum AvaTourCtaTarget {
  /// AVA Супермаркет.
  supermarket,

  /// Бозорга маҳсулот қўшиш — Аралаш «＋» шакли, «Қаерда сотасиз?» (`openNewProduct`).
  marketProduct,

  /// ④ танлов варағи ([kAvaTourSheets]).
  skillsSheet,

  /// ⑤ танлов варағи.
  transportSheet,

  /// ＋ → «Онлайн дўкон».
  myShop,

  /// Реклама маркази.
  adCenter,

  /// Робот тугмалари варағи (6 тугма; чат йўқ).
  robotSheet,
}

/// Қадам амали (②…⑦).
AvaTourCtaTarget avaTourCtaTarget(AvaTourStepId step) => switch (step) {
      AvaTourStepId.buy => AvaTourCtaTarget.supermarket,
      AvaTourStepId.markets => AvaTourCtaTarget.marketProduct,
      AvaTourStepId.skills => AvaTourCtaTarget.skillsSheet,
      AvaTourStepId.transport => AvaTourCtaTarget.transportSheet,
      AvaTourStepId.business => AvaTourCtaTarget.myShop,
      AvaTourStepId.ai => AvaTourCtaTarget.robotSheet,
    };

/// Амал тугмаси ўрнида «Рўйхатдан ўтиш» чиқадими (меҳмон ва фақат рўйхатдан ўтганга амал).
bool avaTourCtaIsRegister(AvaTourStepSpec s, {required bool registered}) => s.registeredOnly && !registered;

/// Танлов варағи бандлари — бош экран/＋ менюсидаги ўша оқим ва ўша дарвоза (модул ёпиқ — банд кўринмайди).
enum AvaTourSheetItem {
  /// ＋ → «Хизмат».
  service,

  /// «Вакансиялар» (бош экран карточкаси).
  vacancies,

  /// Вакансия бериш (вакансиялар экранидаги «＋» шакли).
  hire,

  /// ＋ → «Репетитор бўлиш».
  tutor,

  /// ＋ → «Уй ошпази».
  homeCook,

  /// Маҳаллий такси (бош экран карточкаси).
  taxi,

  /// Шаҳарлараро (бош экран карточкаси).
  intercity,

  /// Маршрут такси (бош экран карточкаси).
  marshrut,

  /// ＋ → «Ҳайдовчи бўлиш» (Иш панели).
  driver,

  /// Юк ташиш — туман ичида (бош экран карточкаси: юк жўнатиш ҳам, юк машинасини эълон қилиш ҳам).
  cargo,

  /// ＋ → «Курьер».
  courier,
}

/// Варақлар (спец 5-банд): ④ ва ⑤.
const kAvaTourSheets = <AvaTourCtaTarget, List<AvaTourSheetItem>>{
  AvaTourCtaTarget.skillsSheet: [
    AvaTourSheetItem.service,
    AvaTourSheetItem.vacancies,
    AvaTourSheetItem.hire,
    AvaTourSheetItem.tutor,
    AvaTourSheetItem.homeCook,
  ],
  AvaTourCtaTarget.transportSheet: [
    AvaTourSheetItem.taxi,
    AvaTourSheetItem.intercity,
    AvaTourSheetItem.marshrut,
    AvaTourSheetItem.driver,
    AvaTourSheetItem.cargo,
    AvaTourSheetItem.courier,
  ],
};

const kAvaTourSheetItemKeys = <AvaTourSheetItem, String>{
  AvaTourSheetItem.service: 'tour_sheet_service',
  AvaTourSheetItem.vacancies: 'tour_sheet_vacancies',
  AvaTourSheetItem.hire: 'tour_sheet_hire',
  AvaTourSheetItem.tutor: 'tour_sheet_tutor',
  AvaTourSheetItem.homeCook: 'tour_sheet_home_cook',
  AvaTourSheetItem.taxi: 'tour_sheet_taxi',
  AvaTourSheetItem.intercity: 'tour_sheet_intercity',
  AvaTourSheetItem.marshrut: 'tour_sheet_marshrut',
  AvaTourSheetItem.driver: 'tour_sheet_driver',
  AvaTourSheetItem.cargo: 'tour_sheet_cargo',
  AvaTourSheetItem.courier: 'tour_sheet_courier',
};

/// Якундаги танлов (намуна `CHOICES`) — фойдаланувчи қизиқиши; кейин «Бугун AVA'да» «Кун имконияти» тартиби шундан.
/// Эски қийматлар ([avaTourPersonaFromName]): `drive` → [car], `all` → йўқ.
enum AvaTourPersona { save, sell, job, biz, car, cust, ai }

const kAvaTourChoiceKeys = <AvaTourPersona, String>{
  AvaTourPersona.save: 'tour_choice_save',
  AvaTourPersona.sell: 'tour_choice_sell',
  AvaTourPersona.job: 'tour_choice_job',
  AvaTourPersona.biz: 'tour_choice_biz',
  AvaTourPersona.car: 'tour_choice_car',
  AvaTourPersona.cust: 'tour_choice_cust',
  // Эга 2026-12-19: «AVA ёрдамчиси» (намунадаги «AVA AI ёрдамчиси» эмас).
  AvaTourPersona.ai: 'tour_choice_ai',
};

/// Танлов очадиган оқим (намуна `CHOICES` 3-устуни).
AvaTourCtaTarget avaTourChoiceTarget(AvaTourPersona p) => switch (p) {
      AvaTourPersona.save => AvaTourCtaTarget.supermarket,
      AvaTourPersona.sell => AvaTourCtaTarget.marketProduct,
      AvaTourPersona.job => AvaTourCtaTarget.skillsSheet,
      AvaTourPersona.biz => AvaTourCtaTarget.myShop,
      AvaTourPersona.car => AvaTourCtaTarget.transportSheet,
      AvaTourPersona.cust => AvaTourCtaTarget.adCenter,
      AvaTourPersona.ai => AvaTourCtaTarget.robotSheet,
    };

/// Танлов фақат рўйхатдан ўтганга (③–⑥ қадамлари каби, ҳозирги қоида): меҳмонда «Рўйхатдан ўтиш».
bool avaTourChoiceNeedsRegistration(AvaTourPersona p) =>
    const {AvaTourPersona.sell, AvaTourPersona.job, AvaTourPersona.biz, AvaTourPersona.car}.contains(p);

/// Сақланган қиймат → қизиқиш (эски v1 қийматлари: `drive` → [AvaTourPersona.car], `all` ва номаълум → `null`).
AvaTourPersona? avaTourPersonaFromName(String? name) {
  if (name == 'drive') return AvaTourPersona.car;
  for (final p in AvaTourPersona.values) {
    if (p.name == name) return p;
  }
  return null;
}

/// Тур ўзи кўрсатиладими — БИТТА белги ([AvaTourStore.kSeen], эга 2026-12-17): янги фойдаланувчи ҳам, янгиланишдан
/// кейинги эски фойдаланувчи ҳам бир марта кўради; кейин фақат «Иловани таништир» ([AvaTourHub.request]) орқали.
bool shouldAutoShowAvaTour({required bool seen}) => !seen;

/// Саломлашиш учун исм — биринчи сўз (бўш — исмсиз салом).
String avaTourFirstName(String fullName) {
  final t = fullName.trim();
  if (t.isEmpty) return '';
  return t.split(RegExp(r'\s+')).first;
}

/// Тур қандай тугади.
enum AvaTourEnd {
  /// Якунда танлов + «Бошлаш».
  finished,

  /// «Ўтказиб юбориш».
  skipped,

  /// «×» ёки «орқага».
  closed,

  /// Саломлашишда ёки якунда «Кейинроқ».
  later,

  /// Қадам амали ёки варақ банди ([AvaTourOutcome.target], [AvaTourOutcome.item]) — мавжуд экран очилади.
  cta,

  /// Меҳмон «Рўйхатдан ўтиш»ни босди.
  register,
}

@immutable
class AvaTourOutcome {
  const AvaTourOutcome(this.end, {this.target, this.item, this.persona, this.reachedEnd = false});

  final AvaTourEnd end;

  /// Очиладиган оқим (амал ёки танлов); `null` — йўқ.
  final AvaTourCtaTarget? target;

  /// Варақдан танланган банд ([target] — варақ бўлса).
  final AvaTourSheetItem? item;

  /// Якундаги танлов (қизиқиш).
  final AvaTourPersona? persona;

  /// Якун карточкасигача етиб борилди (тур охиригача кўрилди — танлов бўлмаса ҳам).
  final bool reachedEnd;

  bool get completed => end == AvaTourEnd.finished || reachedEnd;

  /// Тур бош экранда тугади (якун, «Ўтказиб юбориш», «×») — бош экран силлиқ тепага қайтади (2026-12-17 веб
  /// текшируви: экран охирги қадам жойида қолиб кетарди). Амал/рўйхатдан ўтиш — бошқа экран очилади; «Кейинроқ» —
  /// экран сурилмайди.
  bool get returnsHomeToTop => end == AvaTourEnd.finished || end == AvaTourEnd.skipped || end == AvaTourEnd.closed;
}

/// Қурилмадаги белгилар (SharedPreferences, ҳар бири try/catch — хусусий ойна/тозаланган маълумотда ҳам ишлайди).
/// Firestore'га ЁЗИЛМАЙДИ.
class AvaTourStore {
  const AvaTourStore();

  /// Тур ўзи бир марта кўрсатилди (кейин фақат «Иловани таништир» орқали).
  static const kSeen = 'ava_tour_seen_v1';

  /// Тур охиригача кўрилди (йўқ бўлса «Бугун AVA'да» ичида [Иловани таништир] таклиф қилинади — B4).
  static const kDone = 'ava_tour_done_v1';

  /// Қизиқиш ([AvaTourPersona.name]; фақат қурилмада). Калит v1 билан бир хил — эски қийматлар ўқишда кўчирилади.
  static const kPersona = 'ava_tour_persona_v1';

  Future<SharedPreferences?> _prefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (e) {
      debugPrint('[AvaTour] PREFS_UNAVAILABLE: $e');
      return null;
    }
  }

  /// Ўқиш хатоси (масалан, калитда бошқа турдаги қиймат) — `null`.
  Future<T?> _get<T>(T? Function(SharedPreferences p) read) async {
    try {
      final p = await _prefs();
      return p == null ? null : read(p);
    } catch (e) {
      debugPrint('[AvaTour] PREFS_READ_FAILED: $e');
      return null;
    }
  }

  Future<bool> seen() async => await _get((p) => p.getBool(kSeen)) ?? false;

  Future<bool> done() async => await _get((p) => p.getBool(kDone)) ?? false;

  Future<AvaTourPersona?> persona() async => avaTourPersonaFromName(await _get((p) => p.getString(kPersona)));

  Future<void> markSeen() => _set((p) => p.setBool(kSeen, true));

  Future<void> markDone() => _set((p) => p.setBool(kDone, true));

  Future<void> savePersona(AvaTourPersona persona) => _set((p) => p.setString(kPersona, persona.name));

  Future<void> _set(Future<bool> Function(SharedPreferences p) write) async {
    try {
      final p = await _prefs();
      if (p != null) await write(p);
    } catch (e) {
      debugPrint('[AvaTour] PREFS_WRITE_FAILED: $e');
    }
  }
}

/// «Иловани таништир» — турни қайта очиш (робот тугмаси ва «Бугун AVA'да» шуни чақиради). Бош саҳифа ([HomeScreen])
/// [requests]ни тинглайди ва турни «Бош» табида очади.
abstract final class AvaTourHub {
  static final ValueNotifier<int> requests = ValueNotifier<int>(0);

  static void request() => requests.value++;

  /// Тур якунида танлов қилингач (танланган оқим очилиб ёпилгач) — «Бугун AVA'да».
  static Future<void> Function(BuildContext context)? afterFinish;
}
