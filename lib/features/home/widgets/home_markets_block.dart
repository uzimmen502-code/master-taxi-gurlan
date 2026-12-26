import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../markets/data/market_taxonomy_repository.dart';
import '../../markets/domain/market_taxonomy.dart';
import '../../supermarket/data/supermarket_repository.dart';
import '../controllers/home_card_hints.dart';
import '../../supermarket/domain/sm_basket.dart' show smBasketImage, smFoodCityTitleKey;
import '../../supermarket/domain/sm_holiday.dart';
import '../home_module_gate.dart';
import 'ava_section.dart' show homeSectionLinkWidth, kHomeSectionGap, kHomeSectionLinkTap;
import 'home_cards_crowd_overlay.dart';
import 'home_lite_cards.dart';

/// Бош саҳифадаги «Бозорлар» блоки (STAGE 12, эга 2026-11-16; «енгил дизайн» 2026-11-20).
///
/// Бозор карточкалари вертикал рўйхатда, эга белгилаган ТАРТИБДА (йиғилмайди —
/// эга рад этди). Ҳар карточка ўз модул дарвозаси билан ([HomeModuleGate.showInGrid]);
/// биронтаси кўринмаса — блок умуман йўқ. Босилганда очиш мантиғи чақирувчида
/// (`home_screen.dart`, мавжуд helper'лар: `openMarket`, `_openGated`, `_openWholesale`, `_openModule`).
class HomeMarketEntry {
  const HomeMarketEntry({
    required this.id,
    required this.moduleId,
    required this.titleKey,
    required this.sloganKey,
    this.imagePath,
    this.icon,
    this.taxonomyMarketId,
  });

  /// Блок ичидаги ID (тест/калит учун): `supermarket` … `china`.
  final String id;

  /// Админ дарвозаси (`kKnownModuleIds`).
  final String moduleId;
  final String titleKey;

  /// Карточка расми (100×64, cover); `null` бўлса [icon] (вақтинча, эга расм бермагунча).
  final String? imagePath;
  final IconData? icon;

  /// Таксономиядаги бозор (`taxonomy/markets`) — [openMarket] шу ID билан очади.
  final String? taxonomyMarketId;

  /// Қисқа изоҳ — lang калити (эга 2026-11-20 матнлари).
  final String sloganKey;
}

/// «Бозорлар» блоки сарлавҳаси — бош экран ва админ «Ҳудудлар ва хизматлар» гуруҳи (эга 2026-12-06).
const kHomeMarketsBlockTitleKey = 'home_markets_block_title';

/// Эга тартиби (2026-11-28): AVA Супермаркет · [саватча — [HomeMarketsBlock.basketCard]] · Электроника ·
/// Маиший техника · Деҳқон · Гўшт · Мол · Хизматлар бозори · Мошина · Уй-жой · Тилла бозори (эга 2026-12-18, 2-тур:
/// Уй-жойдан кейин) · Улгуржи · Заводлар · Хитой товарлари.
/// «Аралаш бозор» карточкаси олиб ташланди (Аралаш маҳсулот тасмаси бош саҳифада қолади).
const kHomeMarketEntries = <HomeMarketEntry>[
  // «AVA Супермаркет» (эга 2026-11-20): блок ТЕПАСИДА. Дарвоза: модул ёқилган ВА сервер
  // `getSupermarketAccess.allowed` ([visibleHomeMarkets] `supermarketAllowed`). Расм — эга берган (2026-11-20).
  HomeMarketEntry(
    id: 'supermarket',
    moduleId: 'supermarket',
    titleKey: 'home_market_supermarket_title',
    imagePath: 'assets/images/markets/market_supermarket_v2.webp', // v2: оқ четлар — карточка эни/бўйи ўзгарса ҳам «Онлайн Супермаркет» тўлиқ кўринади
    icon: Icons.local_grocery_store_rounded,
    sloganKey: 'home_market_supermarket_slogan',
  ),
  HomeMarketEntry(
    id: 'electronics',
    moduleId: 'electronics_market',
    titleKey: 'home_module_electronics_market',
    imagePath: 'assets/images/markets/market_electronics_v2.webp',
    taxonomyMarketId: 'electronics',
    sloganKey: 'home_market_electronics_slogan',
  ),
  HomeMarketEntry(
    id: 'appliances',
    moduleId: 'appliances_market',
    titleKey: 'home_module_appliances_market',
    imagePath: 'assets/images/markets/market_appliances_v2.webp',
    taxonomyMarketId: 'appliances',
    sloganKey: 'home_market_appliances_slogan',
  ),
  HomeMarketEntry(
    id: 'farm',
    moduleId: 'farm_market',
    titleKey: 'home_module_farm_market',
    imagePath: 'assets/images/markets/market_farm_v2.webp',
    taxonomyMarketId: 'farm',
    sloganKey: 'home_market_farm_slogan',
  ),
  HomeMarketEntry(
    id: 'meat',
    moduleId: 'meat_market',
    titleKey: 'home_module_meat_market',
    imagePath: 'assets/images/markets/market_meat_v2.webp',
    taxonomyMarketId: 'meat',
    sloganKey: 'home_market_meat_slogan',
  ),
  HomeMarketEntry(
    id: 'livestock',
    moduleId: 'livestock_market',
    titleKey: 'home_module_livestock_market',
    imagePath: 'assets/images/markets/market_livestock_v3.webp',
    taxonomyMarketId: 'livestock',
    sloganKey: 'home_market_livestock_slogan',
  ),
  // Эга 2026-11-20: бош саҳифадаги «Яқиндаги хизматлар» бўлими ўрнига — мавжуд хизматлар
  // рўйхати (jobs, kind=service), дарвоза `jobs`. Расм — эга чизгани (2026-11-20, 3-тур).
  HomeMarketEntry(
    id: 'services',
    moduleId: 'jobs',
    titleKey: 'home_market_services_title',
    imagePath: 'assets/images/home/card_services_market_v1.webp',
    icon: Icons.handyman_rounded,
    sloganKey: 'home_market_services_slogan',
  ),
  HomeMarketEntry(
    id: 'auto',
    moduleId: 'auto_market',
    titleKey: 'home_module_auto_market',
    imagePath: 'assets/images/markets/market_auto_v3.webp',
    taxonomyMarketId: 'auto',
    sloganKey: 'home_market_auto_slogan',
  ),
  HomeMarketEntry(
    id: 'realty',
    moduleId: 'realty',
    titleKey: 'home_module_realty',
    imagePath: 'assets/images/markets/market_realty_v2.webp',
    sloganKey: 'home_market_realty_slogan',
  ),
  // «Тилла бозори» (эга 2026-12-18, 2-тур): «Уй-жой бозори»дан ДАРРОВ КЕЙИН (аввал рўйхат охирида эди). Дарвоза
  // `gold_market` (сукут ёпиқ). Ўз экранлари (умумий `MarketScreen` эмас) — `taxonomyMarketId` йўқ, очиш
  // `home_screen.dart` `_openHomeMarket` → `openGoldMarket`. Расм — эга берган баннернинг тақинчоқли қисми (2026-12-18).
  HomeMarketEntry(
    id: 'gold',
    moduleId: 'gold_market',
    titleKey: 'home_module_gold_market',
    imagePath: 'assets/images/markets/market_gold_v1.webp',
    icon: Icons.diamond_outlined,
    sloganKey: 'home_market_gold_slogan',
  ),
  HomeMarketEntry(
    id: 'wholesale',
    moduleId: 'wholesale_market',
    titleKey: 'home_module_wholesale',
    imagePath: 'assets/images/markets/market_wholesale_v2.webp',
    sloganKey: 'home_market_wholesale_slogan',
  ),
  // «Заводлар» (эга 2026-11-28): алоҳида бўлим ўрнига шу рўйхатда. Завод = бизнес харитаси объекти — дарвоза
  // `business_map`; очиш — `FactoriesScreen` (`home_screen.dart` `_openHomeMarket`).
  HomeMarketEntry(
    id: 'factories',
    moduleId: 'business_map',
    titleKey: 'factory_title',
    imagePath: kHomeFactoriesCardImage,
    sloganKey: 'home_lite_factories_caption',
  ),
  HomeMarketEntry(
    id: 'china',
    moduleId: 'china_market',
    titleKey: 'home_market_china_title',
    imagePath: 'assets/images/markets/market_china_v2.webp',
    sloganKey: 'home_market_china_slogan',
  ),
];

/// Иловада бозор маҳсулотига буюртма бериш ёқилганми (Гўшт шиори танлови).
///
/// ALMASHTIRISH NUQTASI: ҳозир клиентда бизнес-буюртма учун дарвоза/флаг
/// ЙЎҚ — шунинг учун `false` ва Гўштда `sloganNoOrder` кўрсатилади. Буюртма
/// ёқилганда шу ерни сервер флагига улаш керак (таксономиядаги `slogan`
/// «етказиб беришдан фойдаланинг» матнига ўтади).
const bool kMarketInAppOrderingEnabled = false;

/// Таксономия шиори: буюртма ёқилмаган бўлса ва `sloganNoOrder` бор бўлса — у,
/// акс ҳолда `slogan`. Таксономия йўқ/бузилган бўлса — бўш сатр (карточка сарлавҳа билан қолади).
String taxonomyMarketSlogan(
  MarketDef? def,
  String lang, {
  bool inAppOrdering = kMarketInAppOrderingEnabled,
}) {
  if (def == null) return '';
  if (!inAppOrdering && def.sloganNoOrder.isNotEmpty) {
    return localizedName(def.sloganNoOrder, lang);
  }
  return localizedName(def.slogan, lang);
}

/// Бозор мақсадли фаол байрам карточкаси (эга 2026-11-28): сарлавҳа — байрам номи, расм — шу бозор карточкаси
/// расми ([kHomeMarketEntries] `taxonomyMarketId` бўйича), дарвоза — шу бозор модули. Супермаркетга боғлиқ эмас.
/// Байрам йўқ / мақсад бозор эмас / бозор модули яширин — `null`.
HomeLiteCardData? holidayMarketCardFor(
  HolidayOccasion? occasion, {
  required String lang,
  required String caption,
  required bool Function(String moduleId) isVisible,
  required void Function(HolidayTarget target) onOpen,
}) {
  final t = occasion?.target;
  if (occasion == null || t == null || !t.isMarket) return null;
  HomeMarketEntry? entry;
  for (final e in kHomeMarketEntries) {
    if (e.taxonomyMarketId == t.market) entry = e;
  }
  if (entry != null && !isVisible(entry.moduleId)) return null;
  return HomeLiteCardData(
    id: 'holiday_market',
    title: occasion.name(lang),
    caption: caption,
    imagePath: entry?.imagePath,
    icon: Icons.celebration_rounded,
    onTap: () => onOpen(t),
  );
}

/// «FOOD City» карточкаси (эга 2026-12-06): Супермаркет карточкаси ёнидаги «Менинг ҳафталик харид саватчам» ўрнида —
/// босилса Супермаркетнинг «Озиқ-овқат» экрани тўғридан-тўғри ([onTap], чақирувчида дарвоза билан). Ном таржимасиз
/// «FOOD City»; туғилган кун режимида (`smBasketBirthdayMode`, 0..7 кун) — «Туғилган кун саватчаси» ва туғилган кун
/// расми ([smFoodCityTitleKey] / [smBasketImage]). Карточка қачон кўриниши — чақирувчида ([HomeMarketsBlock.basketCard] /
/// [HomeMarketsBlock.supermarketBasketCard]).
HomeLiteCardData foodCityHomeCard(BuildContext context, {required bool birthday, required VoidCallback onTap}) =>
    HomeLiteCardData(
      id: 'foodcity',
      title: context.tr(smFoodCityTitleKey(birthday: birthday)),
      caption: context.tr('foodcity_caption'),
      icon: Icons.local_grocery_store_rounded,
      imagePath: smBasketImage(birthday: birthday),
      fit: HomeLiteImageFit.cover,
      onTap: onTap,
    );

/// Дарвоза бўйича кўринадиган карточкалар — [kHomeMarketEntries] тартибида.
/// Эга 2026-12-03 (12-01 «доимий кўринсин» қарори бекор): супермаркет ҳам бошқа бозорлар каби «Ҳудудлар ва хизматлар»
/// модул созламаси бўйича — модул ёпиқ ҳудудда КЎРИНМАЙДИ. Эга 2026-12-06 «модул ёпиқ бўлса кўринмасин»: админ
/// истисноси (2026-11-28) бекор — ҳамма учун бир хил. [supermarketAllowed] (сервер рухсати) кўринишга таъсир
/// қилмайди — дарвоза ягона манба.
List<HomeMarketEntry> visibleHomeMarkets(
  bool Function(String moduleId) isVisible, {
  bool supermarketAllowed = false,
}) =>
    [
      for (final e in kHomeMarketEntries)
        if (isVisible(e.moduleId)) e,
    ];

class HomeMarketsBlock extends StatefulWidget {
  const HomeMarketsBlock({
    super.key,
    required this.onOpen,
    this.isVisible,
    this.loadTaxonomy,
    this.loadSupermarketAccess,
    this.basketCard,
    this.supermarketBasketCard,
    this.holidayMarketCard,
    this.titleTrailing,
    this.titleTrailingLabel = '',
    this.crowdCeilingKey,
    this.crowdPaused,
    this.crowdHidden,
    this.viewerName = '',
    this.viewerGender = '',
  });

  /// Одамчалар анимацияси ёзувлари шу виджет (бош экранда — қидирув майдончаси) остигача кўтарилади
  /// ([HomeCardsCrowdOverlay.ceilingKey], эга 2026-12-04). `null` — Супермаркет карточкасининг тепа четигача.
  final GlobalKey? crowdCeilingKey;

  /// `true` бўлганда (бош экранда — қидирув натижалари очиқ) одамчалар анимацияси тўхтайди
  /// ([HomeCardsCrowdOverlay.paused], эга 2026-12-15).
  final ValueListenable<bool>? crowdPaused;

  /// `true` бўлганда (бош экранда — тур очиқ) одамчалар қатлами умуман чизилмайди ([HomeCardsCrowdOverlay.hidden]).
  final ValueListenable<bool>? crowdHidden;

  /// Эга 2026-12-06: одамчалар фойдаланувчини исми билан чақиради ([HomeCardsCrowdOverlay.viewerName] /
  /// [HomeCardsCrowdOverlay.viewerGender]). Бўш ёки жинс номаълум — чақириш йўқ.
  final String viewerName;
  final String viewerGender;

  /// [titleTrailing] ёрлиғи (эни шу бўйича ўлчанади).
  final String titleTrailingLabel;

  /// «Бозорлар» сарлавҳаси қаторининг ўнг четидаги виджет (эга 2026-11-28: «Барча хизматлар ›» ҳаволаси).
  /// Бозор карточкаси бўлмаса ҳам кўринади (ҳавола йўқолиб қолмасин).
  final Widget? titleTrailing;

  /// Бозор мақсадли фаол байрам карточкаси (Қурбон ҳайит → Мол бозори; эга 2026-11-28) — саватчадан кейин.
  /// Супермаркет рухсатига БОҒЛИҚ ЭМАС; дарвоза — [holidayMarketCardFor]; `null` — йўқ.
  final HomeLiteCardData? holidayMarketCard;

  /// «Туғилган кун саватчаси / Менинг ҳафталик харид саватчам» (эга 2026-11-28: «Эълон ва хизматлар»дан шу ерга;
  /// эга 2026-12-06 дан — «FOOD City», [foodCityHomeCard]) — Супермаркетдан кейин (у бўлмаса — биринчи). Дарвоза ва
  /// сарлавҳа/расм — чақирувчида; `null` — карточка йўқ.
  final HomeLiteCardData? basketCard;

  /// Эга 2026-12-01 («саватча карточкаси бўлиши шарт»): Супермаркет карточкаси кўринса, [basketCard] `null` бўлса ҳам
  /// саватча шу маълумот билан доим унинг остида (иккаласи устида [HomeCardsCrowdOverlay] анимацияси). Саватча
  /// экрани ҳам супермаркет рухсатини талаб қилади — Супермаркет карточкаси кўринган бўлса, рухсат бор.
  final HomeLiteCardData? supermarketBasketCard;

  /// Тест учун; сукут — [SupermarketAccessCache.get] (`getSupermarketAccess`, 5 дақ кеш).
  /// Фақат `supermarket` модули дарвозадан ўтса чақирилади (37-банд).
  final Future<bool> Function()? loadSupermarketAccess;

  final void Function(HomeMarketEntry entry) onOpen;

  /// Тест учун; сукут — [HomeModuleGate.showInGrid].
  final bool Function(String moduleId)? isVisible;

  /// Тест учун; сукут — [MarketTaxonomyRepository.load]. Карточка матни lang калитидан;
  /// таксономия бу ерда фақат олдиндан юкланади (бозор экрани тез очилсин).
  final Future<MarketTaxonomy> Function()? loadTaxonomy;

  @override
  State<HomeMarketsBlock> createState() => _HomeMarketsBlockState();
}

class _HomeMarketsBlockState extends State<HomeMarketsBlock> {
  // Охирги маълум ҳолат (телефонда) — карточка илова очилиши билан чиқади; сервер жавоби келгач янгиланади.
  bool _smAllowed = SupermarketAccessCache.cached?.allowed ?? HomeCardHints.smAllowed;
  bool _smRequested = false;

  @override
  void initState() {
    super.initState();
    if (widget.loadTaxonomy != null || MarketTaxonomyRepository.cached == null) _load();
  }

  Future<void> _loadSmAccess() async {
    try {
      final ok = await (widget.loadSupermarketAccess?.call() ??
          SupermarketAccessCache.get(FirebaseSupermarketApi()).then((a) => a.allowed));
      if (widget.loadSupermarketAccess == null) unawaited(HomeCardHints.saveSm(ok));
      if (mounted && ok != _smAllowed) setState(() => _smAllowed = ok);
    } catch (e) {
      debugPrint('[HomeMarketsBlock] SUPERMARKET_ACCESS_FAILED: $e');
    }
  }

  Future<void> _load() async {
    try {
      await (widget.loadTaxonomy ?? MarketTaxonomyRepository.load)();
    } catch (e) {
      // Карточка таксономиясиз ҳам ишлайди; хато фақат логда (25-банд).
      debugPrint('[HomeMarketsBlock] MARKET_TAXONOMY_LOAD_FAILED: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isVisible = widget.isVisible ?? HomeModuleGate.showInGrid;
    // Сервер рухсати фақат модул дарвозадан ўтса сўралади (дарвоза кейинроқ юкланса ҳам — шу build'да).
    if (!_smRequested && isVisible('supermarket')) {
      _smRequested = true;
      _loadSmAccess();
    }
    final items = visibleHomeMarkets(isVisible, supermarketAllowed: _smAllowed);
    final smFirst = items.isNotEmpty && items.first.id == 'supermarket';
    final basket = widget.basketCard ?? (smFirst ? widget.supermarketBasketCard : null);
    final occasion = widget.holidayMarketCard;
    if (items.isEmpty && basket == null && occasion == null) {
      final trailing = widget.titleTrailing;
      if (trailing == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: kHomeSectionGap),
        child: Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            width: homeSectionLinkWidth(context, widget.titleTrailingLabel),
            height: kHomeSectionLinkTap,
            child: trailing,
          ),
        ),
      );
    }
    final basketAt = smFirst ? 1 : 0;
    return HomeLiteSection(
      key: const ValueKey('home_markets_block'),
      title: context.tr(kHomeMarketsBlockTitleKey),
      titleTrailing: widget.titleTrailing,
      titleTrailingLabel: widget.titleTrailingLabel,
      // Супермаркет + саватча ёнма-ён бўлса — одамчалар анимацияси (эга 2026-12-01); 2026-12-04 дан фақат
      // Супермаркет карточкаси устида, саватча тоза.
      leadingPairWrapper: smFirst && basket != null
          ? (pair) => HomeCardsCrowdOverlay(
                phrases: [for (var i = 1; i <= 7; i++) context.tr('home_crowd_p$i')],
                topCardHeight: kHomeLiteCardHeight,
                ceilingKey: widget.crowdCeilingKey,
                paused: widget.crowdPaused,
                hidden: widget.crowdHidden,
                // Эга 2026-12-17: ҳар совуқ ишга тушишда юради (эга 2026-12-26: 5 с), кейин эрийди; эга 2026-12-18: кейин доим дам (10 с) →
                // кўриниш (5 с) → … (соат фақат кўриниб турганда; [homeCrowdCycleAt]).
                runLimit: kHomeCrowdColdStartRun,
                viewerName: widget.viewerName,
                viewerGender: widget.viewerGender,
                callTexts: (
                  male1: context.tr('home_crowd_call_1m'),
                  female1: context.tr('home_crowd_call_1f'),
                  male2: context.tr('home_crowd_call_2m'),
                  female2: context.tr('home_crowd_call_2f'),
                  third: context.tr('home_crowd_call_3'),
                ),
                child: pair,
              )
          : null,
      cards: [
        for (final e in items)
          HomeLiteCardData(
            id: 'market_${e.id}',
            title: context.tr(e.titleKey),
            caption: context.tr(e.sloganKey),
            imagePath: e.imagePath,
            icon: e.icon,
            onTap: () => widget.onOpen(e),
          ),
      ]..insertAll(basketAt, [if (basket != null) basket, if (occasion != null) occasion]),
    );
  }
}