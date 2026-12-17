import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/service_config_holder.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/payment_provider_launcher.dart';
import '../../models/home_module.dart';
import '../agro_pickup/screens/milk_pickup_screen.dart';
import '../assistant/assistant_entry.dart';
import '../carpet_wash/screens/carpet_wash_screen.dart';
import '../ev_charging/screens/ev_charging_map_screen.dart';
import '../incentives/screens/auto_hub_screen.dart';
import '../../models/job_ad.dart';
import '../jobs/jobs_sections.dart';
import '../jobs/screens/jobs_screen.dart';
import '../logistics/data/logistics_repository.dart';
import '../logistics/screens/incoming_parcels_screen.dart';
import '../logistics/screens/logistics_home_screen.dart';
import '../oil_change/screens/oil_change_home_screen.dart';
import '../realty/screens/realty_screen.dart';
import '../relatives/screens/relatives_screen.dart';
import '../restaurants/data/restaurants_repository.dart';
import '../restaurants/screens/restaurants_list_screen.dart';
import '../tv_market/screens/tv_market_feed_screen.dart';
import '../wholesale/models/wholesale_product.dart';
import '../wholesale/screens/wholesale_market_screen.dart';
import '../yuk_intercity/screens/yuk_intercity_screen.dart';
import '../yuk_local/screens/yuk_local_screen.dart';
import 'controllers/home_controller.dart';
import 'home_directions.dart';
import 'home_module_gate.dart';
import 'home_modules_catalog.dart';
import 'home_screen.dart' show needPhoneForAction;
import 'screens/courier_services_hub_screen.dart';
import 'widgets/service_spotlight_item.dart';

// Аввал шу файлда эди — ташқи импортлар бузилмасин.
export 'home_directions.dart' show kAllServicesHiddenIds;

/// Хизмат катаклари бажарадиган амаллар.
///
/// Рўйхат `home_screen.dart` дан шу ерга кўчирилди: у «Барча хизматлар»
/// экрани учун керак, бош саҳифадаги карусел эса олиб ташланди. Амаллар
/// параметр сифатида берилади — каталог экранга боғланиб қолмайди.
class HomeServiceActions {
  const HomeServiceActions({
    required this.push,
    required this.openModule,
    required this.openYukModule,
    required this.openPayment,
    required this.openDating,
    required this.showComingSoon,
    this.datingTileVisible = true,
    this.aiChatTileVisible = true,
  });

  final Future<void> Function(Widget screen) push;
  final Future<void> Function(HomeModule module) openModule;
  final Future<void> Function(String moduleId, Widget screen) openYukModule;
  final Future<void> Function(PaymentProviderApp app) openPayment;
  final Future<void> Function() openDating;
  final void Function() showComingSoon;

  /// Танишув плиткаси (эга 2026-11-29): ёш 18..50 дан ташқари — `false` (`datingGridTileVisible`).
  final bool datingTileVisible;

  /// «chatgpt» (AVA AI) плиткаси (эга 2026-12-17): эркин AI чат сервер калити ўчиқ бўлса — `false`
  /// (`AssistantChatGate.open`, робот варақаси билан бир қоида); плитка кўринмайди.
  final bool aiChatTileVisible;
}

/// Курьер уланган хизматлар (эга, 2026-10-19: «Курьер хизмати» босилганда
/// курьер уланган БАРЧА хизматлар кўрсатилсин). Манба — репо:
/// `courier_screen.dart` курьерга нон/платформа буюртмаси, ресторан буюртмаси
/// (`restaurants_courier_claimed`), гилам ва сут қабул вазифаларини беради.
/// «Улгуржи бозор» (ичида AVA дўкони маҳсулотлари) — эга ТАСДИҚЛАДИ (2026-10-20): буюртмаларини курьер етказади.
/// «Хитой бозори» эга тасдиқламади — рўйхатда йўқ.
const kCourierConnectedModuleIds = <String>[
  'bread',
  'restaurants',
  'carpet_wash',
  'milk',
  'wholesale_market'
];

/// [kCourierConnectedModuleIds] дан бош саҳифада КЎРИНАДИГАНлари (админ дарвозаси),
/// шу тартибда. Босилганда хизматнинг ўз кириш мантиғи ишлайди.
List<ServiceSpotlightItem> courierConnectedServices(
  BuildContext context, {
  required HomeServiceActions a,
}) {
  final byId = {
    for (final e in buildHomeServices(context, a: a)) e.moduleId: e
  };
  return [
    for (final id in kCourierConnectedModuleIds)
      if (byId[id] != null && HomeModuleGate.showInGrid(byId[id]!.gate))
        byId[id]!,
  ];
}

/// Бош саҳифа хизматлар ҚАТОРИДА кўрсатилмайдиган плиткалар (STAGE 12, эга 2026-11-16):
/// улар «Бозорлар» блокига ўтди ([HomeMarketsBlock]). Модул/дарвоза ўзгармайди; «Барча
/// хизматлар» экрани ва курьер рўйхати [buildHomeServices]ни тўлиқ ишлатаверади.
const kHomeRowExcludedServiceIds = <String>{'wholesale_market', 'china_market', 'realty'};

/// Бош саҳифа хизматлар қатори учун: [kHomeRowExcludedServiceIds]сиз.
List<ServiceSpotlightItem> homeRowServices(List<ServiceSpotlightItem> all) => [
      for (final e in all)
        if (!kHomeRowExcludedServiceIds.contains(e.moduleId)) e,
    ];

/// «Барча хизматлар» экрани учун рўйхат: [kAllServicesHiddenIds] дан ташқари.
List<ServiceSpotlightItem> allServicesScreenItems(List<ServiceSpotlightItem> all) => [
      for (final e in all)
        if (!kAllServicesHiddenIds.contains(e.moduleId)) e,
    ];

/// Плитка ёрлиғи — [kHomeServiceLabelKeys] дан (эга 2026-12-06: бош экран ва админ «Ҳудудлар ва хизматлар» учун
/// ягона манба; `home_directions.dart`).
String _tileLabel(BuildContext context, String tileId) => context.tr(kHomeServiceLabelKeys[tileId]!);

/// Иловадаги барча хизматлар — тартиби билан ([kHomeServiceLabelKeys] тартиби билан бир хил; тест қулфлайди).
///
/// Кўринадиганини филтрлаш чақирувчида (`HomeModuleGate.showInGrid`).
List<ServiceSpotlightItem> buildHomeServices(
  BuildContext context, {
  required HomeServiceActions a,
}) {
  return <ServiceSpotlightItem>[
    ServiceSpotlightItem(
      moduleId: 'local_taxi',
      label: _tileLabel(context, 'local_taxi'),
      // Эга 2026-11-28: бош экрандаги «Транспорт» карточкаси расми билан бир хил.
      imagePath: 'assets/images/home/card_local_taxi_v1.webp',
      onTap: () => a.openModule(
        HomeModulesCatalog.byId('local_taxi'),
      ),
    ),
    ServiceSpotlightItem(
      moduleId: 'intercity',
      label: _tileLabel(context, 'intercity'),
      imagePath: 'assets/images/home/card_intercity_v1.webp',
      onTap: () => a.openModule(
        HomeModulesCatalog.byId('intercity'),
      ),
    ),
    ServiceSpotlightItem(
      moduleId: 'marshrut',
      label: _tileLabel(context, 'marshrut'),
      // Эга 2026-11-28: бош экрандаги «Транспорт» карточкаси расми билан бир хил.
      imagePath: 'assets/images/home/card_marshrut_v1.webp',
      onTap: () => a.openModule(
        HomeModulesCatalog.byId('marshrut'),
      ),
    ),
    ServiceSpotlightItem(
      moduleId: 'yuk_local',
      label: _tileLabel(context, 'yuk_local'),
      imagePath: 'assets/images/home/card_yuk_local_v1.webp',
      onTap: () => a.openYukModule(
        'yuk_local',
        const YukLocalScreen(),
      ),
    ),
    ServiceSpotlightItem(
      moduleId: 'yuk_intercity',
      label: _tileLabel(context, 'yuk_intercity'),
      imagePath: 'assets/images/home/card_yuk_intercity_v1.webp',
      onTap: () => a.openYukModule(
        'yuk_intercity',
        const YukIntercityScreen(),
      ),
    ),
    // «Кафе-Ресторан» (D-REST-6, 2026-10-08). «Тез кунда» бўлса —
    // INTERNAL синовчи (сервер `testerIds`) барибир киради (logistics
    // намунаси, 42-банд).
    ServiceSpotlightItem(
      moduleId: 'restaurants',
      label: _tileLabel(context, 'restaurants'),
      imagePath: 'assets/images/home/card_restaurants_v1.webp',
      onTap: () async {
        final openable = ServiceConfigHolder.isOpenable('restaurants');
        if (!openable && !await RestaurantsRepository().hasAccess()) {
          a.showComingSoon();
          return;
        }
        await a.push(const RestaurantsListScreen());
      },
    ),
    // `jobs` модули — иккита алоҳида плитка (эга қарори, 2026-10-06):
    // «Эълонлар» ва «Хизматлар», ҳар бирининг ўз ранги. Админ дарвозаси
    // иккаласи учун битта — `jobs` (`gateId`).
    ServiceSpotlightItem(
      moduleId: JobsSections.adsTileId,
      gateId: JobsSections.gateId,
      label: _tileLabel(context, JobsSections.adsTileId),
      imagePath: 'assets/images/home/card_new_ads_v1.webp',
      onTap: () {
        if (!ServiceConfigHolder.isOpenable(JobsSections.gateId)) {
          a.showComingSoon();
          return;
        }
        a.push(const JobsScreen(kind: AdKind.ad));
      },
    ),
    ServiceSpotlightItem(
      moduleId: JobsSections.servicesTileId,
      gateId: JobsSections.gateId,
      label: _tileLabel(context, JobsSections.servicesTileId),
      imagePath: 'assets/images/home/card_services_market_v1.webp',
      icon: Icons.handyman_rounded,
      iconColor: Colors.white,
      onTap: () {
        if (!ServiceConfigHolder.isOpenable(JobsSections.gateId)) {
          a.showComingSoon();
          return;
        }
        a.push(const JobsScreen(kind: AdKind.service));
      },
    ),
    ServiceSpotlightItem(
      moduleId: 'cheap_products_home',
      label: _tileLabel(context, 'cheap_products_home'),
      imagePath: 'assets/images/markets/market_aralash_v2.webp',
      onTap: () => a.openModule(
        HomeModulesCatalog.byId('cheap_products_home'),
      ),
    ),
    // «AVA ДЎКОНИ» плиткаси ОЛИБ ТАШЛАНДИ (эга қарори, 2026-10-06): AVA
    // дўкони тўлиқ Улгуржига ўтди — ҳамма фаол AVA товари «Улгуржи бозор»
    // лентасида, сават/ҳамён/етказиб бериш оқими ўзгармаган (товар
    // босилганда AVA дўкони тафсилоти очилади).
    ServiceSpotlightItem(
      moduleId: 'tv_market',
      label: _tileLabel(context, 'tv_market'),
      imagePath: 'assets/images/services/service_tv_market_v1.webp',
      icon: Icons.play_circle_filled_rounded,
      iconColor: const Color(0xFFFF1744),
      onTap: () {
        if (!ServiceConfigHolder.isOpenable('tv_market')) {
          a.showComingSoon();
          return;
        }
        a.push(const TvMarketFeedScreen());
      },
    ),
    ServiceSpotlightItem(
      moduleId: 'bread',
      label: _tileLabel(context, 'bread'),
      imagePath: 'assets/images/services/service_bread.webp',
      iconScale: 1.15,
      onTap: () => a.openModule(
        HomeModulesCatalog.byId('bread'),
      ),
    ),
    ServiceSpotlightItem(
      moduleId: 'oil_change',
      label: _tileLabel(context, 'oil_change'),
      imagePath: 'assets/images/services/service_oil_change_v2.webp',
      onTap: () => a.push(
        const OilChangeHomeScreen(),
      ),
    ),
    ServiceSpotlightItem(
      moduleId: 'circles',
      label: _tileLabel(context, 'circles'),
      imagePath: 'assets/images/services/service_relatives_v2.webp',
      onTap: () => a.push(const RelativesScreen()),
    ),
    if (a.datingTileVisible)
    ServiceSpotlightItem(
      moduleId: 'dating',
      label: _tileLabel(context, 'dating'),
      imagePath: 'assets/images/home/card_dating_v1.webp',
      icon: Icons.favorite_rounded,
      iconColor: const Color(0xFFE53935),
      iconScale: 1.05,
      onTap: () => a.openDating(),
    ),
    if (a.aiChatTileVisible)
    ServiceSpotlightItem(
      moduleId: 'chatgpt',
      label: _tileLabel(context, 'chatgpt'),
      imagePath: 'assets/images/services/service_chatgpt_v1.webp',
      icon: Icons.auto_awesome_rounded,
      iconColor: const Color(0xFF10A37F),
      onTap: () => openAssistantEntry(
        context,
        phone: context.read<HomeController>().phone,
        push: a.push,
      ),
    ),
    ServiceSpotlightItem(
      moduleId: 'courier',
      label: _tileLabel(context, 'courier'),
      imagePath: 'assets/images/services/service_courier.webp',
      onTap: () async {
        if (!ServiceConfigHolder.isOpenable('courier')) {
          a.showComingSoon();
          return;
        }
        final phone = phoneDigits(
          context.read<HomeController>().phone,
        );
        if (phone.length < 9) {
          needPhoneForAction(context);
          return;
        }
        await a.push(
          CourierServicesHubScreen(
              items: courierConnectedServices(context, a: a)),
        );
      },
    ),
    // AVA Logistics (Relay) — посилка жўнатиш. Admin «Ҳудудлар ва
    // хизматлар»да `logistics` ёқилмагунча гридда кўринмайди. «Тез кунда»
    // бўлса — INTERNAL синовчи (сервер `testerIds`) барибир киради (42-банд).
    ServiceSpotlightItem(
      moduleId: 'logistics',
      label: _tileLabel(context, 'logistics'),
      imagePath: 'assets/images/home/card_post_v1.webp',
      icon: Icons.local_post_office_rounded,
      iconColor: Colors.white,
      onTap: () async {
        final phone = phoneDigits(context.read<HomeController>().phone);
        final openable = ServiceConfigHolder.isOpenable('logistics');
        if (phone.length < 9) {
          openable ? needPhoneForAction(context) : a.showComingSoon();
          return;
        }
        if (!openable && !await LogisticsRepository().hasAccess()) {
          // Модуль ҳали ёпиқ (INTERNAL), лекин бу одамга посилка келаётган бўлса — фақат
          // кузатув экрани очилади (эга 2026-11-29: қабул қилувчи курьерни кузатсин).
          final incoming = await logisticsIncomingOrEmpty();
          if (incoming.isNotEmpty) {
            await a.push(IncomingParcelsScreen(initial: incoming));
            return;
          }
          a.showComingSoon();
          return;
        }
        await a.push(LogisticsHomeScreen(ownerId: canonicalPhoneId(phone)));
      },
    ),
    ServiceSpotlightItem(
      moduleId: 'milk',
      label: _tileLabel(context, 'milk'),
      imagePath: 'assets/images/services/service_milk.webp',
      iconScale: 1.15,
      onTap: () => a.push(const MilkPickupScreen()),
    ),
    // «Авто шина» → «Менинг машинам» (эга 2026-11-02): AVA дўкони машина маҳсулотлари + бонус + AVA сервис.
    ServiceSpotlightItem(
      moduleId: 'tire',
      label: _tileLabel(context, 'tire'),
      imagePath: 'assets/images/services/service_tire.webp',
      onTap: () {
        final phone = phoneDigits(context.read<HomeController>().phone);
        if (phone.length < 9) {
          needPhoneForAction(context);
          return;
        }
        a.push(AutoHubScreen(uid: phone, initialCategory: 'tire'));
      },
    ),
    ServiceSpotlightItem(
      moduleId: 'car_wash',
      label: _tileLabel(context, 'car_wash'),
      imagePath: 'assets/images/services/service_car_wash.webp',
      onTap: () {},
    ),
    ServiceSpotlightItem(
      moduleId: 'carpet_wash',
      label: _tileLabel(context, 'carpet_wash'),
      imagePath: 'assets/images/services/service_carpet_wash.webp',
      onTap: () => a.push(const CarpetWashScreen()),
    ),
    ServiceSpotlightItem(
      moduleId: 'ev_charging',
      label: _tileLabel(context, 'ev_charging'),
      imagePath: 'assets/images/services/service_ev_charging.webp',
      onTap: () => a.push(const EvChargingMapScreen()),
    ),
    ServiceSpotlightItem(
      moduleId: 'realty',
      label: _tileLabel(context, 'realty'),
      imagePath: 'assets/images/markets/market_realty_v2.webp',
      icon: Icons.apartment_rounded,
      onTap: () => a.push(const RealtyScreen()),
    ),
    ServiceSpotlightItem(
      moduleId: 'pay_click',
      label: _tileLabel(context, 'pay_click'),
      svgPath: 'assets/images/services/service_pay_click.svg',
      onTap: () => a.openPayment(kClickApp),
    ),
    ServiceSpotlightItem(
      moduleId: 'pay_payme',
      label: _tileLabel(context, 'pay_payme'),
      svgPath: 'assets/images/services/service_pay_payme.svg',
      onTap: () => a.openPayment(kPaymeApp),
    ),
    ServiceSpotlightItem(
      moduleId: 'pay_paynet',
      label: _tileLabel(context, 'pay_paynet'),
      imagePath: 'assets/images/services/service_pay_paynet.png',
      onTap: () => a.openPayment(kPaynetApp),
    ),
    ServiceSpotlightItem(
      moduleId: 'wholesale_market',
      label: _tileLabel(context, 'wholesale_market'),
      imagePath: 'assets/images/markets/market_wholesale_v2.webp',
      icon: Icons.warehouse_outlined,
      iconColor: const Color(0xFF6D4C41),
      onTap: () {
        if (!ServiceConfigHolder.isOpenable('wholesale_market')) {
          a.showComingSoon();
          return;
        }
        a.push(WholesaleMarketScreen(
          userPhone: canonicalPhoneId(
            context.read<HomeController>().phone,
          ),
        ));
      },
    ),
    ServiceSpotlightItem(
      moduleId: 'china_market',
      label: _tileLabel(context, 'china_market'),
      imagePath: 'assets/images/markets/market_china_v2.webp',
      icon: Icons.local_shipping_outlined,
      iconColor: const Color(0xFF0E7C72),
      onTap: () {
        if (!ServiceConfigHolder.isOpenable('china_market')) {
          a.showComingSoon();
          return;
        }
        a.push(WholesaleMarketScreen(
          userPhone: canonicalPhoneId(
            context.read<HomeController>().phone,
          ),
          market: WholesaleProduct.marketChina,
        ));
      },
    ),
  ];
}
