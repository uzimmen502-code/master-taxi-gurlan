import 'package:flutter/foundation.dart';

import '../../models/job_ad.dart';
import '../jobs/jobs_sections.dart';
import 'widgets/home_lite_cards.dart';
import 'widgets/home_markets_block.dart';

// Бош экран ЙЎНАЛИШЛАРИ — контекстсиз тавсиф (эга 2026-12-06: «Веб Админда "Ҳудудлар ва хизматлар" рўйхати Телефон
// Бош экранидаги йўналишлар билан бир хил ва бир тилда бўлсин (Кириллда)»).
//
// Ягона манба (§7): бош экран виджетлари карточка/плитка ёрлиғини ШУ ердаги (ва шу ер ўқийдиган) жадваллардан олади,
// админ «Ҳудудлар ва хизматлар» матрицаси эса қаторлар тартиби ва номини [homeDirectionSections] дан қуради.
// Манбалар (бош экран тепадан пастга):
//   1. «Бозорлар»            — [kHomeMarketEntries] (`home_markets_block.dart`);
//   2. «Эълон ва хизматлар»  — [homeAdsServicesCardIds] тартиби + [kHomeAdsServicesCardTitleKeys] / [kHomeAdsServicesCardModules];
//   3. «Транспорт ва логистика» — [kHomeTransportCardOrder] + [kHomeTransportCardTitleKeys] (поезд, авиа, суғурта —
//      эга 2026-12-19 дан шу бўлимда);
//   4. «Барча хизматлар»     — [kHomeServiceLabelKeys] (`buildHomeServices` ёрлиқлари), [kAllServicesHiddenIds]сиз.
// Бош экран тасмалари (Аралаш, EV, Бизнес, AVAGram) алоҳида гуруҳ эмас: улар модуллари юқоридаги рўйхатларда бор.

/// «Барча хизматлар» экрани сарлавҳаси (экраннинг ўзи ва «Бозорлар» қаторидаги ҳавола).
const kHomeAllServicesTitleKey = 'home_services_all_title';

/// «Барча хизматлар» экранида яширилган хизматлар (эга 2026-11-28: курьер тугмаси).
/// Модулнинг ўзи ёпилмайди — бошқа кириш жойлари ўзгармайди.
const Set<String> kAllServicesHiddenIds = {'courier'};

/// Хизмат плиткаси (`ServiceSpotlightItem.moduleId`) → ёрлиқ калити. `buildHomeServices` ёрлиқни ШУ жадвалдан олади;
/// тартиб = плиткалар тартиби (тест қулфлайди).
final Map<String, String> kHomeServiceLabelKeys = {
  'local_taxi': 'home_module_local',
  'intercity': 'home_module_intercity',
  'marshrut': 'home_module_marshrut',
  'yuk_local': 'home_module_yuk_local',
  'yuk_intercity': 'home_module_yuk_intercity',
  'restaurants': 'home_module_restaurants',
  JobsSections.adsTileId: JobsSections.titleKeyFor(AdKind.ad),
  JobsSections.servicesTileId: JobsSections.titleKeyFor(AdKind.service),
  'cheap_products_home': 'home_module_cheap_products',
  'tv_market': 'home_module_tv_market',
  'bread': 'home_module_bread',
  'oil_change': 'home_module_oil_change',
  'circles': 'home_module_relatives',
  'dating': 'dating_short_label',
  'chatgpt': 'home_module_chatgpt',
  'courier': 'home_module_courier',
  'logistics': 'parcel',
  'milk': 'milk_short_label',
  'tire': 'auto_hub_title',
  'car_wash': 'home_module_car_wash',
  'carpet_wash': 'home_module_carpet',
  'ev_charging': 'home_module_ev_charging',
  'realty': 'home_module_realty',
  'pay_click': 'home_module_click',
  'pay_payme': 'home_module_payme',
  'pay_paynet': 'home_module_paynet',
  'wholesale_market': 'home_module_wholesale',
  'china_market': 'home_module_china',
};

/// Плитка → админ дарвозаси (`ServiceSpotlightItem.gate`): `jobs` модулининг иккинчи плиткаси («Хизматлар») ҳам
/// `jobs` дарвозасида; қолганларида плитка ID = дарвоза.
String homeServiceGateFor(String tileId) =>
    tileId == JobsSections.servicesTileId ? JobsSections.gateId : tileId;

/// Бош экрандаги битта карточка/плитка: қайси админ модули дарвозасида ва қайси ном билан.
@immutable
class HomeDirectionFace {
  const HomeDirectionFace({required this.moduleId, required this.labelKey, this.detailKey});

  /// Админ дарвозаси (`kKnownModuleIds`).
  final String moduleId;

  /// Карточка/плитка сарлавҳаси калити (`assets/lang/*.json`).
  final String labelKey;

  /// Бир карточка бир нечта модулни очса (Пул ўтказмалари → Payme/Click/Paynet) — шу модулнинг ўз номи.
  final String? detailKey;

  String label(String Function(String key) tr) =>
      detailKey == null ? tr(labelKey) : '${tr(labelKey)} — ${tr(detailKey!)}';
}

/// Бош экран бўлими ва унинг карточкалари — экрандаги тартибда.
@immutable
class HomeDirectionSection {
  const HomeDirectionSection({
    required this.id,
    required this.titleKey,
    required this.faces,
    this.nonModuleCardIds = const [],
  });

  final String id;
  final String titleKey;
  final List<HomeDirectionFace> faces;

  /// Бўлимдаги модулга боғланмаган карточкалар: админ матрицасида қатори йўқ. «Суғурта» 2026-12-06 дан модул
  /// (`car_insurance`) — бу рўйхатда эмас.
  final List<String> nonModuleCardIds;
}

/// «Эълон ва хизматлар» — катта ёшли (18..50) томошабин кўрадиган тўлиқ тартиб (барча дарвоза очиқ, суғурта босқичи ҳам).
List<String> _adsServicesCardOrder() => homeAdsServicesCardIds(
      isVisible: (_) => true,
      viewerBirthDate: '${DateTime.now().year - 30}-01-01',
      restaurantsAllowed: true,
    );

/// Бош экран йўналишлари — тепадан пастга: «Бозорлар» → «Эълон ва хизматлар» → «Транспорт ва логистика» →
/// «Барча хизматлар». Ҳар бир бўлимда — экрандаги тартиб (дарвозалар очиқ деб).
List<HomeDirectionSection> homeDirectionSections() {
  final adsCards = _adsServicesCardOrder();
  return [
    HomeDirectionSection(
      id: 'markets',
      titleKey: kHomeMarketsBlockTitleKey,
      faces: [
        for (final e in kHomeMarketEntries) HomeDirectionFace(moduleId: e.moduleId, labelKey: e.titleKey),
      ],
    ),
    HomeDirectionSection(
      id: 'ads_services',
      titleKey: kHomeAdsServicesSectionTitleKey,
      faces: [
        for (final card in adsCards)
          if (kHomeAdsServicesCardModules[card] case final modules?)
            for (final m in modules)
              HomeDirectionFace(
                moduleId: m,
                labelKey: kHomeAdsServicesCardTitleKeys[card]!,
                detailKey: modules.length > 1 ? kHomeServiceLabelKeys[m] : null,
              ),
      ],
      nonModuleCardIds: [
        for (final card in adsCards)
          if (!kHomeAdsServicesCardModules.containsKey(card)) card,
      ],
    ),
    HomeDirectionSection(
      id: 'transport',
      titleKey: kHomeTransportSectionTitleKey,
      faces: [
        for (final id in kHomeTransportCardOrder)
          HomeDirectionFace(moduleId: id, labelKey: kHomeTransportCardTitleKeys[id]!),
      ],
    ),
    HomeDirectionSection(
      id: 'all_services',
      titleKey: kHomeAllServicesTitleKey,
      faces: [
        for (final e in kHomeServiceLabelKeys.entries)
          if (!kAllServicesHiddenIds.contains(e.key))
            HomeDirectionFace(moduleId: homeServiceGateFor(e.key), labelKey: e.value),
      ],
    ),
  ];
}
