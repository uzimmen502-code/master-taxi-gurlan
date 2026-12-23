import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/payment_provider_launcher.dart'
    show PaymentProviderApp, kClickApp, kPaymeApp, kPaynetApp, openPaymentProviderApp;
import '../../../main.dart' show MyApp;
import '../../../models/active_trip.dart';
import '../../../models/job_ad.dart';
import '../../../models/order_news_group.dart';
import '../../../models/realty_listing.dart';
import '../../../models/user_address.dart';
import '../../../repositories/realty_repository.dart';
import '../../../repositories/rides_repository.dart';
import '../../../repositories/user_repository.dart';
import '../../ads/screens/cheap_products_screen.dart';
import '../../agro_pickup/screens/milk_pickup_screen.dart';
import '../../bread/screens/bread_screen.dart';
import '../../business_orders/screens/business_order_screen.dart';
import '../../car_insurance/widgets/car_insurance_home_section.dart'
    show carInsuranceHomeVisible, openCarInsuranceWith;
import '../../carpet_wash/screens/carpet_wash_screen.dart';
import '../../demand_offer/data/demand_repository.dart';
import '../../demand_offer/domain/canonical_id.dart' show isSameUser;
import '../../demand_offer/domain/demand_enums.dart';
import '../../demand_offer/intent/intent_router.dart';
import '../../demand_offer/presentation/activity/demand_activity_entry.dart'
    show kDemandUiAdapters;
import '../../demand_offer/presentation/demand_composer/demand_composer_screen.dart';
import '../../demand_offer/ui_adapters/demand_ui_adapter.dart' show IntentResult;
import '../../ev_charging/screens/ev_charging_map_screen.dart';
import '../../factories/screens/factories_screen.dart';
import '../../gold_market/domain/gold_market.dart' show kGoldCategoryIds, kGoldMarketId, kGoldModuleId;
import '../../gold_market/gold_nav.dart' show openGoldShowcase;
import '../../gold_market/open_gold_market.dart' show openGoldMarket;
import '../../home/home_intent_router.dart' show demandPointFromAddress;
import '../../home/home_module_gate.dart';
import '../../home/home_screen.dart'
    show needPhoneForAction, openProfileScreen, openWalletScreenFor;
import '../../incentives/screens/auto_hub_screen.dart';
import '../../intercity_taxi/passenger/screens/intercity_taxi_screen.dart';
import '../../jobs/screens/jobs_screen.dart';
import '../../local_taxi/passenger/screens/local_taxi_active_trip_screen.dart';
import '../../local_taxi/passenger/screens/local_taxi_screen.dart';
import '../../local_taxi/passenger/screens/searching_screen.dart';
import '../../logistics/data/logistics_repository.dart';
import '../../logistics/screens/logistics_home_screen.dart';
import '../../logistics/screens/logistics_order_screen.dart';
import '../../markets/open_market.dart' as markets;
import '../../marshrut/passenger/screens/marshrut_taxi_screen.dart';
import '../../my_shop/my_shop_entry.dart' as my_shop;
import '../../oil_change/screens/oil_change_home_screen.dart';
import '../../profile/screens/news_hub_screen.dart';
import '../../profile/screens/order_news_detail_screen.dart';
import '../../realty/screens/add_realty_listing_screen.dart';
import '../../realty/screens/my_realty_listings_screen.dart';
import '../../realty/screens/realty_detail_screen.dart';
import '../../realty/screens/realty_screen.dart';
import '../../relatives/screens/relatives_screen.dart';
import '../../restaurants/data/restaurants_repository.dart';
import '../../restaurants/domain/restaurant_models.dart';
import '../../restaurants/domain/restaurants_access.dart';
import '../../restaurants/open_restaurant_checked.dart';
import '../../restaurants/screens/courier_tracking_screen.dart';
import '../../restaurants/screens/restaurant_order_screen.dart';
import '../../restaurants/screens/restaurant_screen.dart';
import '../../restaurants/screens/restaurants_list_screen.dart';
import '../../supermarket/screens/sm_basket_screen.dart' show openSmBasket;
import '../../supermarket/screens/sm_food_city_screen.dart' show openFoodCity;
import '../../supermarket/screens/sm_group_entry_screen.dart'
    show openSmGroupDirect;
import '../../supermarket/screens/sm_holiday_screen.dart' show openHolidayBasket;
import '../../supermarket/screens/supermarket_home_screen.dart'
    show openSupermarketWith;
import '../../tutors/open_tutors.dart' show openTutorCabinet, openTutorsSection;
import '../../tutors/screens/tutor_list_screen.dart';
import '../../tutors/tutor_catalog.dart' show kTutorSubjects;
import '../../tv_market/models/tv_shop.dart';
import '../../tv_market/repositories/tv_shop_repository.dart';
import '../../tv_market/screens/tv_market_feed_screen.dart';
import '../../tv_market/screens/tv_shop_item_detail_screen.dart';
import '../../vacancies/screens/vacancies_screen.dart';
import '../../vacancies/screens/vacancy_form_screen.dart';
import '../../wholesale/screens/wholesale_market_screen.dart';
import '../../wholesale/screens/wholesale_order_detail_screen.dart';
import '../../yuk_intercity/screens/yuk_intercity_screen.dart';
import '../../yuk_local/screens/yuk_local_screen.dart';
import '../digest/ava_digest_hub.dart' show AvaDigestHub;
import '../digest/ava_digest_model.dart' show AvaDigestAction;
import '../screens/price_search_screen.dart';
import 'ava_agent_runtime.dart';
import 'ava_ai_contract.dart';

// AVA AI навигатори (шартнома v1 §3, эга 2026-12-15). Ҳар нишон — МАВЖУД очувчи (янги экран йўқ).
// Очишдан олдин БИР жойда: модул дарвозаси (фаол туман), телефон, синовчи/босқич рухсати.
// Ҳеч бир нишон ўзи ҳеч нарса ЯРАТМАЙДИ: `SearchingScreen` фақат мавжуд сафар id си билан,
// `MarshrutWaitingScreen` умуман йўқ (тест `ava_navigator_test.dart` қулфлайди).

/// Нишон параметри тури (текширув учун).
enum AvaParamKind {
  /// Firestore ID шакли: `[A-Za-z0-9_-]{1,128}` (push навигацияси билан бир хил).
  id,

  /// Қисқа матн (шаҳар, бўлим): ≤ 80 белги, бошқарув белгисиз.
  text,

  /// Қидирув/сўров матни: ≤ 200 белги, бошқарув белгисиз.
  query,

  /// `jobs.home` тури: `ad` | `service`.
  kind,

  /// Репетитор фани — [kTutorSubjects] дан.
  subject,
}

/// Нишон спецификацияси: модул (шартнома §3 / `functions/ava_ai/contract.js` `TARGETS`), параметрлар, телефон.
class AvaNavSpec {
  const AvaNavSpec({
    this.module,
    this.required = const {},
    this.optional = const {},
    this.needsPhone = false,
  });

  /// `null` — модул дарвозаси йўқ (шартномада `module: null`).
  final String? module;
  final Map<String, AvaParamKind> required;
  final Map<String, AvaParamKind> optional;

  /// Мавжуд очувчи телефон талаб қилади (эълон/буюртма эгаси, ҳамён, сўров) — бўлмаса `needPhoneForAction`.
  final bool needsPhone;
}

const _id = AvaParamKind.id;
const _text = AvaParamKind.text;
const _query = AvaParamKind.query;

/// 42 нишон (шартнома v1 §3). Калитлар [kAvaTargetIds] билан АЙНАН бир хил (тест текширади).
const Map<String, AvaNavSpec> kAvaNavSpecs = {
  'intercity.search': AvaNavSpec(module: 'intercity', optional: {'from': _text, 'to': _text}),
  'local_taxi.home': AvaNavSpec(module: 'local_taxi'),
  'marshrut.home': AvaNavSpec(module: 'marshrut'),
  'yuk_local.home': AvaNavSpec(module: 'yuk_local', optional: {'listingId': _id}, needsPhone: true),
  'yuk_intercity.home': AvaNavSpec(
    module: 'yuk_intercity',
    optional: {'listingId': _id, 'from': _text, 'to': _text},
    needsPhone: true,
  ),
  'supermarket.home': AvaNavSpec(module: 'supermarket', optional: {'groupId': _id, 'weeklyListId': _id}),
  'supermarket.group': AvaNavSpec(module: 'supermarket', required: {'groupId': _id}),
  'supermarket.basket': AvaNavSpec(module: 'supermarket', optional: {'listId': _id}),
  'food_city.home': AvaNavSpec(module: 'supermarket'),
  'holiday.basket': AvaNavSpec(module: 'supermarket', optional: {'occasionId': _id}),
  // Модул дарвозаси [openMarket] ичида (таксономиядаги `moduleId`).
  'market.home': AvaNavSpec(required: {'marketId': _id}, optional: {'category': _text}),
  'wholesale.home': AvaNavSpec(module: 'wholesale_market'),
  'restaurants.list': AvaNavSpec(module: kRestaurantsModuleId),
  'restaurant.page': AvaNavSpec(module: kRestaurantsModuleId, required: {'restaurantId': _id}, optional: {'itemId': _id}),
  'realty.home': AvaNavSpec(module: 'realty'),
  'realty.listing': AvaNavSpec(module: 'realty', required: {'listingId': _id}),
  'realty.my': AvaNavSpec(module: 'realty', optional: {'listingId': _id}, needsPhone: true),
  'shop.item': AvaNavSpec(module: 'tv_market', required: {'itemId': _id}),
  'jobs.home': AvaNavSpec(module: 'jobs', optional: {'kind': AvaParamKind.kind, 'adId': _id}),
  'vacancies.home': AvaNavSpec(module: 'jobs', optional: {'adId': _id}),
  'car_insurance.home': AvaNavSpec(module: 'car_insurance', needsPhone: true),
  'logistics.home': AvaNavSpec(module: 'logistics', needsPhone: true),
  'logistics.order': AvaNavSpec(module: 'logistics', required: {'orderId': _id}, needsPhone: true),
  'demand.composer': AvaNavSpec(module: 'demand_intent', optional: {'intent': _query}, needsPhone: true),
  'tutors.home': AvaNavSpec(module: 'tutors', optional: {'subject': AvaParamKind.subject}),
  'relatives.home': AvaNavSpec(module: 'circles'),
  'ev.map': AvaNavSpec(module: 'ev_charging'),
  'wallet.home': AvaNavSpec(needsPhone: true),
  'price_search.home': AvaNavSpec(module: 'chatgpt', optional: {'query': _query}, needsPhone: true),
  'aralash.home': AvaNavSpec(module: 'cheap_products_home', optional: {'query': _query}),
  'bread.home': AvaNavSpec(module: 'bread', optional: {'productId': _id}),
  'carpet.home': AvaNavSpec(module: 'carpet_wash'),
  'milk.home': AvaNavSpec(module: 'milk'),
  'oil_change.home': AvaNavSpec(module: 'oil_change'),
  // Ўз буюртмаси модул ёпилган бўлса ҳам очилади — push навигацияси билан бир хил (шартнома, merge 2026-12-15).
  'order.supermarket': AvaNavSpec(required: {'orderId': _id}, needsPhone: true),
  'order.restaurant': AvaNavSpec(required: {'orderId': _id}, needsPhone: true),
  'order.wholesale': AvaNavSpec(required: {'orderId': _id}, needsPhone: true),
  'order.business': AvaNavSpec(required: {'orderId': _id}, needsPhone: true),
  'order.courier': AvaNavSpec(required: {'orderId': _id}, needsPhone: true),
  'order.intercity': AvaNavSpec(required: {'bookingId': _id}, needsPhone: true),
  'order.local_taxi': AvaNavSpec(required: {'tripId': _id}, needsPhone: true),
  'orders.all': AvaNavSpec(needsPhone: true),
};

/// «AVA ёрдамчиси» (луғат асосидаги робот, эга 2026-12-23) нишонлари. AI шартномасида ЙЎҚ — фақат илова ичидаги луғат
/// очади (сервер `contract.js` ва `docs/ava_ai_contract_v1.md` ўзгармайди). Ҳаммаси МАВЖУД очувчи; эълон шакллари
/// ҲЕЧ НАРСА нашр қилмайди — «Жойлаштириш»ни фойдаланувчи ўзи босади. Мураккаб кириш йўли бор плиткалар (курьер,
/// Хитой, танишув — телефон, ёш, ташқи бот) бош саҳифа плиткасининг ўз босилиши орқали ([AvaNavDeps.openHomeTile]).
const Map<String, AvaNavSpec> kRobotNavSpecs = {
  // Модул дарвозаси [AvaNavDeps.marketGate] ичида (таксономиядаги `moduleId`; бозорсиз — «Аралаш»).
  'market.add': AvaNavSpec(optional: {'marketId': _id, 'category': _text, 'title': _text}, needsPhone: true),
  'gold.add': AvaNavSpec(module: kGoldModuleId, optional: {'category': _text}, needsPhone: true),
  // «Сотиб оламан» (эга 2026-12-23): бозор шу маҳсулот бўйича (мавжуд қидирув ва бўлим). Дарвоза — [markets.openMarket].
  'market.search': AvaNavSpec(required: {'marketId': _id}, optional: {'category': _text, 'query': _query}),
  // «Сотиб оламан» → Супермаркет гуруҳи таклифлари, бозор кўринишида (эга 2026-12-23; озиқ-овқат ҳам — FOOD City эмас).
  'sm.group': AvaNavSpec(module: 'supermarket', required: {'groupId': _id}),
  // Тилла: бўлим бўлса — шу бўлим витринаси, бўлмаса — тилла бозори.
  'gold.view': AvaNavSpec(module: kGoldModuleId, optional: {'category': _text}),
  'realty.add': AvaNavSpec(module: 'realty', needsPhone: true),
  'jobs.add': AvaNavSpec(module: 'jobs', required: {'kind': AvaParamKind.kind}, optional: {'title': _text}, needsPhone: true),
  'vacancy.add': AvaNavSpec(module: 'jobs', needsPhone: true),
  'yuk_local.driver_add': AvaNavSpec(module: 'yuk_local', needsPhone: true),
  'tutors.join': AvaNavSpec(module: 'tutors', needsPhone: true),
  'services.search': AvaNavSpec(module: 'jobs', optional: {'query': _query}),
  // Варақдаги «Қаердан олсам арзон?» тугмаси билан бир хил: AI чат калити ва «chatgpt» дарвозасига қарамайди.
  'price.where': AvaNavSpec(),
  'courier.home': AvaNavSpec(),
  'china.home': AvaNavSpec(),
  'dating.home': AvaNavSpec(),
  'factories.home': AvaNavSpec(module: 'business_map'),
  // Экрани ЙЎҚ (плитка — «Ҳамкорлик» белгиси, [HomeModuleGate.placeholderModuleIds]): дарвоза мавжуд хабарни айтади.
  'car_wash.home': AvaNavSpec(module: 'car_wash'),
  'tire.home': AvaNavSpec(module: 'tire', needsPhone: true),
  'pay.click': AvaNavSpec(module: 'pay_click'),
  'pay.payme': AvaNavSpec(module: 'pay_payme'),
  'pay.paynet': AvaNavSpec(module: 'pay_paynet'),
  'tv_market.home': AvaNavSpec(module: 'tv_market'),
};

/// Шартнома ёки ёрдамчи нишони.
AvaNavSpec? avaNavSpecOf(String id) => kAvaNavSpecs[id] ?? kRobotNavSpecs[id];

const _kPayApps = <String, PaymentProviderApp>{
  'pay.click': kClickApp,
  'pay.payme': kPaymeApp,
  'pay.paynet': kPaynetApp,
};

const _kPayFailedKeys = <String, String>{
  'pay.click': 'click_open_failed',
  'pay.payme': 'payme_open_failed',
  'pay.paynet': 'paynet_open_failed',
};

final _idRe = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
final _controlRe = RegExp(r'[\x00-\x1F\x7F]');

bool _paramValid(AvaParamKind kind, String v) => switch (kind) {
      AvaParamKind.id => _idRe.hasMatch(v),
      AvaParamKind.text => v.length <= 80 && !_controlRe.hasMatch(v),
      AvaParamKind.query => v.length <= 200 && !_controlRe.hasMatch(v),
      AvaParamKind.kind => v == 'ad' || v == 'service',
      AvaParamKind.subject => kTutorSubjects.contains(v),
    };

/// Нишон параметрлари тўғрими: мажбурийлари бор ва ҳаммаси шаклига мос; номаълум калитлар эътиборсиз.
bool avaTargetParamsValid(AvaNavSpec spec, AvaTarget target) {
  for (final e in spec.required.entries) {
    final v = target.param(e.key);
    if (v == null || !_paramValid(e.value, v)) return false;
  }
  for (final e in spec.optional.entries) {
    final v = target.param(e.key);
    if (v != null && !_paramValid(e.value, v)) return false;
  }
  return true;
}

typedef AvaOpenMarket = Future<void> Function(
  BuildContext context,
  String marketId, {
  Future<void> Function(Widget screen)? push,
  String initialCategory,
});

/// Янги эълон шакли ([my_shop.openNewProduct]); [title] — ном олдиндан ёзилади (нашр қилинмайди).
typedef AvaOpenNewProduct = Future<void> Function(
  BuildContext context, {
  String? market,
  String? category,
  String? title,
});

/// Бозор — бўлим ва қидирув сўзи билан ([markets.openMarket]).
typedef AvaOpenMarketSearch = Future<void> Function(
  BuildContext context,
  String marketId, {
  Future<void> Function(Widget screen)? push,
  String initialCategory,
  String initialQuery,
});

/// Навигатор боғлиқликлари — сукут: ҳақиқий репозиторийлар ва мавжуд ёрдамчилар; тестда фейклар.
class AvaNavDeps {
  const AvaNavDeps({
    this.readPhone = _prefsPhone,
    this.restaurantsTester = _restaurantsTester,
    this.logisticsTester = _logisticsTester,
    this.carInsuranceAvailable = carInsuranceHomeVisible,
    this.loadRealtyListing = _realtyListing,
    this.loadShopItem = _shopItem,
    this.loadTrip = _trip,
    this.loadUserAddress = _userAddress,
    this.detectIntent = _detectIntent,
    this.loadRestaurant,
    this.openMarket = markets.openMarket,
    this.rootNavigator = _rootNavigator,
    this.promptPhone = needPhoneForAction,
    this.showBlocked = HomeModuleGate.onTapBlocked,
    this.showMessage = _snack,
    this.openProfile = openProfileScreen,
    this.now = _now,
    this.openNewProduct = _openNewProduct,
    this.marketGate = _marketGate,
    this.openHomeTile = _openHomeTile,
    this.openPayment = _openPayment,
    this.openMarketSearch = markets.openMarket,
    this.openGoldView = _openGoldView,
  });

  /// «Сотиб оламан»: бозор шу маҳсулот бўйича.
  final AvaOpenMarketSearch openMarketSearch;

  /// Тилла: бўлим витринаси ([openGoldShowcase]) ёки тилла бозори ([openGoldMarket]).
  final Future<void> Function(BuildContext context, String? category) openGoldView;

  /// «AVA ёрдамчиси» (эга 2026-12-23): бозор эълон шакли.
  final AvaOpenNewProduct openNewProduct;

  /// Бозор модули дарвозаси ([markets.marketModuleOpen]; бозорсиз — «Аралаш» модули). Ёпиқ — хабар айтилган, `false`.
  final Future<bool> Function(BuildContext context, String marketId) marketGate;

  /// Бош саҳифа плиткасининг ўз босилиши ([AvaDigestHub.homeRunner], `tile`). Бош саҳифа уланмаган — `false`.
  final Future<bool> Function(BuildContext context, String tileId) openHomeTile;

  /// Тўлов иловаси (Click / Payme / Paynet) — мавжуд ташқи очувчи. Очилмади — `false`.
  final Future<bool> Function(String targetId) openPayment;

  /// Жорий телефон (рақамлар) — `SharedPreferences.user_phone`: `HomeController.phone` нинг ўша манбаси,
  /// HomeScreen нусхасисиз ишлайди (push навигацияси каби).
  final Future<String> Function() readPhone;

  /// Кафе-ресторан INTERNAL синовчиси (`RestaurantsRepository.hasAccess`).
  final Future<bool> Function() restaurantsTester;

  /// AVA Logistics INTERNAL синовчиси (`LogisticsRepository.hasAccess`).
  final Future<bool> Function() logisticsTester;

  /// Суғурта сервер босқичи (`carInsuranceHomeVisible` — бош саҳифа карточкасининг ўша дарвозаси).
  final Future<bool> Function(String phone) carInsuranceAvailable;
  final Future<RealtyListing?> Function(String id) loadRealtyListing;
  final Future<TvShopItem?> Function(String id) loadShopItem;
  final Future<ActiveTrip?> Function(String id) loadTrip;
  final Future<UserAddress?> Function(String phone) loadUserAddress;
  final Future<IntentResult> Function(String text) detectIntent;

  /// `null` — [openRestaurantChecked] нинг ўз юкловчиси.
  final Future<Restaurant?> Function(String id)? loadRestaurant;
  final AvaOpenMarket openMarket;
  final NavigatorState? Function() rootNavigator;
  final void Function(BuildContext context) promptPhone;
  final void Function(BuildContext context, String moduleId) showBlocked;
  final void Function(BuildContext context, String key) showMessage;
  final Future<void> Function(BuildContext context) openProfile;
  final DateTime Function() now;
}

DateTime _now() => DateTime.now();

Future<void> _openNewProduct(BuildContext context, {String? market, String? category, String? title}) =>
    my_shop.openNewProduct(context, market: market, category: category, title: title);

Future<bool> _marketGate(BuildContext context, String marketId) async {
  if (marketId.isNotEmpty) return markets.marketModuleOpen(context, marketId);
  // Бозорсиз «+» — «Аралаш бозор» шакли («Қаерда сотасиз?» чиплари) — шу модул дарвозаси.
  if (HomeModuleGate.canOpen('cheap_products_home')) return true;
  HomeModuleGate.onTapBlocked(context, 'cheap_products_home');
  return false;
}

Future<bool> _openHomeTile(BuildContext context, String tileId) async {
  final run = AvaDigestHub.homeRunner;
  if (run == null) return false;
  unawaited(run(context, AvaDigestAction('tile', tileId)));
  return true;
}

Future<void> _openGoldView(BuildContext context, String? category) =>
    category != null && kGoldCategoryIds.contains(category)
        ? openGoldShowcase(context, category: category)
        : openGoldMarket(context);

Future<bool> _openPayment(String targetId) async {
  final app = _kPayApps[targetId];
  return app != null && await openPaymentProviderApp(app);
}

Future<String> _prefsPhone() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return phoneDigits(prefs.getString('user_phone') ?? '');
  } catch (e) {
    debugPrint('[AvaNavigator] AVA_NAV_PHONE_READ_FAILED: $e');
    return '';
  }
}

Future<bool> _restaurantsTester() => RestaurantsRepository().hasAccess();

Future<bool> _logisticsTester() => LogisticsRepository().hasAccess();

Future<RealtyListing?> _realtyListing(String id) => RealtyRepository().fetchListing(id);

Future<TvShopItem?> _shopItem(String id) => TvShopRepository().fetchItem(id);

Future<ActiveTrip?> _trip(String id) => RidesRepository().getTrip(id);

Future<UserAddress?> _userAddress(String phone) async => (await UserRepository().getById(phone))?.address;

Future<IntentResult> _detectIntent(String text) async => (await IntentRouter.instance()).detect(text);

NavigatorState? _rootNavigator() => MyApp.navigatorKey.currentState;

void _snack(BuildContext context, String key) {
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    SnackBar(content: Text(context.tr(key)), duration: const Duration(seconds: 3)),
  );
}

/// Ягона навигатор (шартнома v1 §3). Очилса — `true` (экран push қилинди); дарвоза/телефон/параметр
/// ёки маълумот топилмаса — `false`, сабаби фойдаланувчига мавжуд хабар билан айтилган.
class AvaNavigator implements AvaNavigatorApi {
  AvaNavigator({AvaNavDeps deps = const AvaNavDeps()}) : _deps = deps;

  final AvaNavDeps _deps;

  /// Икки марта босиш (карточка тугмаси) — иккинчи экран очилмасин: очилиш давомида ва ундан кейин
  /// [kHomeGatedOpenerCooldown] (бош саҳифа карточкаларининг ўша қоидаси).
  bool _busy = false;
  DateTime? _lastOpenAt;

  @override
  bool canHandle(AvaTarget target) {
    final spec = avaNavSpecOf(target.id);
    return spec != null && avaTargetParamsValid(spec, target);
  }

  @override
  Future<bool> open(BuildContext context, AvaTarget target) async {
    final spec = avaNavSpecOf(target.id);
    if (spec == null) return _log(target, false, 'AVA_NAV_UNKNOWN_TARGET');
    if (!avaTargetParamsValid(spec, target)) return _log(target, false, 'AVA_NAV_BAD_PARAMS');
    final last = _lastOpenAt;
    if (_busy || (last != null && _deps.now().difference(last) < kHomeGatedOpenerCooldown)) {
      return _log(target, false, 'AVA_NAV_BUSY');
    }
    _busy = true;
    try {
      final code = await _open(context, target, spec);
      final ok = code == 'OK';
      if (ok) _lastOpenAt = _deps.now();
      return _log(target, ok, code);
    } catch (e) {
      debugPrint('[AvaNavigator] AVA_NAV_FAILED target=${target.id}: $e');
      if (context.mounted) _deps.showMessage(context, 'error_generic');
      return _log(target, false, 'AVA_NAV_FAILED');
    } finally {
      _busy = false;
    }
  }

  bool _log(AvaTarget target, bool ok, String code) {
    // Структурали қатор (24-банд): фақат нишон ва натижа — телефон/ID чиқарилмайди.
    debugPrint('[AvaNavigator] action=open target=${target.id} result=${ok ? 'ok' : 'fail'} code=$code');
    return ok;
  }

  /// Модул дарвозаси (фаол туман) — бош саҳифадаги ўша манбалар.
  Future<bool> _gateOpen(String moduleId) async {
    switch (moduleId) {
      case kRestaurantsModuleId:
        // «Тез кунда» бўлса ҳам INTERNAL синовчи киради — [resolveRestaurantsAccess] ягона манба.
        return resolveRestaurantsAccess(accessCheck: _deps.restaurantsTester);
      case 'logistics':
        // Бош саҳифа «Почта» плиткаси каби: очиқ ёки сервер синовчиси.
        return HomeModuleGate.canOpen(moduleId) || await _deps.logisticsTester();
      default:
        return HomeModuleGate.canOpen(moduleId);
    }
  }

  Future<String> _open(BuildContext context, AvaTarget target, AvaNavSpec spec) async {
    final local = Navigator.maybeOf(context);
    final nav = local ?? _deps.rootNavigator();
    if (nav == null) return 'AVA_NAV_NO_NAVIGATOR';
    // Робот пуфакчаси Navigator'дан юқорида туради — хабар ва ёрдамчилар учун навигатор контексти.
    final ui = local != null ? context : nav.context;

    final module = spec.module;
    if (module != null && !await _gateOpen(module)) {
      if (ui.mounted) _deps.showBlocked(ui, module);
      return 'AVA_NAV_GATE_CLOSED';
    }
    final phone = phoneDigits(await _deps.readPhone());
    if (!ui.mounted) return 'AVA_NAV_UNMOUNTED';
    if (spec.needsPhone && phone.length < 9) {
      _deps.promptPhone(ui);
      return 'AVA_NAV_NEED_PHONE';
    }
    return _openTarget(ui, nav, target, phone);
  }

  /// Экранни очади (кутмайди — `open` экран ёпилишини эмас, очилганини қайтаради).
  String _push(NavigatorState nav, WidgetBuilder builder) {
    unawaited(nav.push<void>(MaterialPageRoute<void>(builder: builder)));
    return 'OK';
  }

  String _started(Future<void> opening) {
    unawaited(opening);
    return 'OK';
  }

  String _notFound(BuildContext ui) {
    if (ui.mounted) _deps.showMessage(ui, 'ai_nav_not_found');
    return 'AVA_NAV_NOT_FOUND';
  }

  Future<String> _openTarget(BuildContext ui, NavigatorState nav, AvaTarget t, String phone) async {
    String? p(String key) => t.param(key);
    switch (t.id) {
      case 'intercity.search':
        return _push(nav, (_) => IntercityTaxiScreen(autoFrom: p('from'), autoTo: p('to')));
      case 'local_taxi.home':
        return _push(nav, (_) => const LocalTaxiScreen());
      case 'marshrut.home':
        return _push(nav, (_) => const MarshrutTaxiScreen());
      case 'yuk_local.home':
        return _push(nav, (_) => YukLocalScreen(highlightListingId: p('listingId')));
      case 'yuk_intercity.home':
        return _push(
          nav,
          (_) => YukIntercityScreen(highlightListingId: p('listingId'), autoFrom: p('from'), autoTo: p('to')),
        );
      case 'supermarket.home':
        return _started(openSupermarketWith(nav, initialGroupId: p('groupId'), initialWeeklyListId: p('weeklyListId')));
      case 'supermarket.group':
        return _started(openSmGroupDirect(nav, groupId: p('groupId')!));
      case 'supermarket.basket':
        return _started(openSmBasket(nav, openListId: p('listId')));
      case 'food_city.home':
        return _started(openFoodCity(nav));
      case 'holiday.basket':
        return _started(openHolidayBasket(nav, occasionId: p('occasionId')));
      case 'market.home':
        return _openMarket(ui, nav, p('marketId')!, p('category') ?? '');
      case 'wholesale.home':
        return _push(nav, (_) => WholesaleMarketScreen(userPhone: canonicalPhoneId(phone)));
      case 'restaurants.list':
        return _push(nav, (_) => const RestaurantsListScreen());
      case 'restaurant.page':
        return _openRestaurant(ui, nav, p('restaurantId')!, p('itemId'));
      case 'realty.home':
        return _push(nav, (_) => const RealtyScreen());
      case 'realty.listing':
        final listing = await _load(() => _deps.loadRealtyListing(p('listingId')!));
        if (!ui.mounted) return 'AVA_NAV_UNMOUNTED';
        if (listing == null) return _notFound(ui);
        return _push(nav, (_) => RealtyDetailScreen(listing: listing));
      case 'realty.my':
        return _push(nav, (_) => MyRealtyListingsScreen(highlightListingId: p('listingId')));
      case 'shop.item':
        final item = await _load(() => _deps.loadShopItem(p('itemId')!));
        if (!ui.mounted) return 'AVA_NAV_UNMOUNTED';
        if (item == null) return _notFound(ui);
        return _push(nav, (_) => TvShopItemDetailScreen(item: item, showShopButton: true, source: 'ai'));
      case 'jobs.home':
        return _push(
          nav,
          (_) => JobsScreen(kind: p('kind') == 'service' ? AdKind.service : AdKind.ad, highlightAdId: p('adId') ?? ''),
        );
      case 'vacancies.home':
        return _push(nav, (_) => VacanciesScreen(highlightAdId: p('adId') ?? ''));
      case 'car_insurance.home':
        // Бош саҳифа карточкасининг ўша иккинчи дарвозаси: сервер босқичи (`insuranceGetMyState.available`).
        if (!await _deps.carInsuranceAvailable(phone)) {
          if (ui.mounted) _deps.showBlocked(ui, 'car_insurance');
          return 'AVA_NAV_GATE_CLOSED';
        }
        return _started(openCarInsuranceWith(nav, phone));
      case 'logistics.home':
        return _push(nav, (_) => LogisticsHomeScreen(ownerId: canonicalPhoneId(phone)));
      case 'logistics.order':
        return _push(nav, (_) => LogisticsOrderScreen(orderId: p('orderId')!, ownerId: canonicalPhoneId(phone)));
      case 'demand.composer':
        return _openDemandComposer(ui, nav, phone, p('intent'));
      case 'tutors.home':
        final subject = p('subject');
        if (subject != null) return _push(nav, (_) => TutorListScreen(subject: subject));
        return _started(openTutorsSection(ui, phone: phone, onNeedPhone: () => _deps.promptPhone(nav.context)));
      case 'relatives.home':
        return _push(nav, (_) => const RelativesScreen());
      case 'ev.map':
        return _push(nav, (_) => const EvChargingMapScreen());
      case 'wallet.home':
        return _started(openWalletScreenFor(ui, phone));
      case 'price_search.home':
        // Эга 2026-12-20 (релиз 154): экранда қидирув йўқ — Супермаркет / FOOD City изоҳи ва тугмалари (`query` эътиборсиз).
        return _push(nav, (_) => const PriceSearchScreen());
      case 'aralash.home':
        return _push(nav, (_) => CheapProductsScreen(initialQuery: p('query') ?? ''));
      case 'bread.home':
        return _push(nav, (_) => BreadScreen(highlightProductId: p('productId')));
      case 'carpet.home':
        return _push(nav, (_) => const CarpetWashScreen());
      case 'milk.home':
        return _push(nav, (_) => const MilkPickupScreen());
      case 'oil_change.home':
        return _push(nav, (_) => const OilChangeHomeScreen());
      case 'order.supermarket':
        // Push навигациясидаги супермаркет буюртмаси тафсилоти (`supermarket_shortage` …).
        return _push(
          nav,
          (_) => OrderNewsDetailScreen(
            group: OrderNewsGroup(orderId: p('orderId')!, messages: const [], orderType: 'platform'),
          ),
        );
      case 'order.restaurant':
        return _push(nav, (_) => RestaurantOrderScreen(orderId: p('orderId')!));
      case 'order.wholesale':
        return _push(
          nav,
          (_) => WholesaleOrderDetailScreen(orderId: p('orderId')!, viewerId: canonicalPhoneId(phone)),
        );
      case 'order.business':
        return _push(nav, (_) => BusinessOrderScreen(orderId: p('orderId')!));
      case 'order.courier':
        return _push(
          nav,
          (_) => CourierTrackingScreen(orderId: p('orderId')!, repository: RestaurantsRepository()),
        );
      case 'order.intercity':
        return _push(nav, (_) => IntercityTaxiScreen(openPickupForBookingId: p('bookingId')));
      case 'order.local_taxi':
        return _openLocalTrip(ui, nav, p('tripId')!, phone);
      case 'orders.all':
        // «Хабарлар» → «Буюртмалар» филтри (push навигацияси `_newsHubTabIndex` = 2).
        return _push(nav, (_) => const NewsHubScreen(initialTabIndex: 2));
      // ── «AVA ёрдамчиси» нишонлари ([kRobotNavSpecs], эга 2026-12-23) ──
      case 'market.add':
        final market = p('marketId') ?? '';
        if (!await _deps.marketGate(ui, market)) return 'AVA_NAV_GATE_CLOSED';
        if (!ui.mounted) return 'AVA_NAV_UNMOUNTED';
        return _started(_deps.openNewProduct(
          ui,
          market: market.isEmpty ? null : market,
          category: p('category'),
          title: p('title'),
        ));
      case 'gold.add':
        return _started(_deps.openNewProduct(ui, market: kGoldMarketId, category: p('category')));
      case 'market.search':
        var opened = false;
        await _deps.openMarketSearch(
          ui,
          p('marketId')!,
          initialCategory: p('category') ?? '',
          initialQuery: p('query') ?? '',
          push: (screen) async {
            opened = true;
            _push(nav, (_) => screen);
          },
        );
        return opened ? 'OK' : 'AVA_NAV_GATE_CLOSED';
      case 'gold.view':
        return _started(_deps.openGoldView(ui, p('category')));
      case 'sm.group':
        // Эга 2026-12-23: Супермаркет ичида (FOOD City қобиғида эмас) — орқага Супермаркет йўналишининг бозори.
        return _started(openSupermarketWith(nav, initialGroupId: p('groupId'), initialGroupBazaar: true));
      case 'realty.add':
        return _push(nav, (_) => const AddRealtyListingScreen());
      case 'jobs.add':
        return _push(
          nav,
          (_) => JobsScreen(
            kind: p('kind') == 'service' ? AdKind.service : AdKind.ad,
            openAddSheet: true,
            initialTitle: p('title') ?? '',
          ),
        );
      case 'vacancy.add':
        return _push(nav, (_) => const VacancyFormScreen());
      case 'yuk_local.driver_add':
        // «Машинам бор» варағи (бош саҳифа «＋» → «Юк ташувчи» йўли).
        return _push(nav, (_) => const YukLocalScreen(openPublish: true));
      case 'tutors.join':
        return _started(openTutorCabinet(ui, phone: phone, onNeedPhone: () => _deps.promptPhone(nav.context)));
      case 'services.search':
        return _push(nav, (_) => JobsScreen(kind: AdKind.service, initialQuery: p('query') ?? ''));
      case 'price.where':
        return _push(nav, (_) => const PriceSearchScreen());
      case 'courier.home':
        return _homeTile(ui, 'courier');
      case 'china.home':
        return _homeTile(ui, 'china_market');
      case 'dating.home':
        return _homeTile(ui, 'dating');
      case 'factories.home':
        return _push(nav, (_) => const FactoriesScreen());
      case 'tire.home':
        // Бош саҳифа «Авто шина» плиткаси: «Менинг машинам», шина бўлими.
        return _push(nav, (_) => AutoHubScreen(uid: phone, initialCategory: 'tire'));
      case 'pay.click':
      case 'pay.payme':
      case 'pay.paynet':
        if (await _deps.openPayment(t.id)) return 'OK';
        if (ui.mounted) _deps.showMessage(ui, _kPayFailedKeys[t.id]!);
        return 'AVA_NAV_EXTERNAL_FAILED';
      case 'tv_market.home':
        return _push(nav, (_) => const TvMarketFeedScreen());
    }
    return 'AVA_NAV_UNKNOWN_TARGET';
  }

  Future<String> _homeTile(BuildContext ui, String tileId) async {
    if (await _deps.openHomeTile(ui, tileId)) return 'OK';
    if (!ui.mounted) return 'AVA_NAV_UNMOUNTED';
    return _notFound(ui);
  }

  /// Юкловчи хатоси (рухсат, тармоқ) — «топилмади» (экран очилмайди, ички хато фақат логда).
  Future<T?> _load<T>(Future<T?> Function() load) async {
    try {
      return await load();
    } catch (e) {
      debugPrint('[AvaNavigator] AVA_NAV_LOAD_FAILED: $e');
      return null;
    }
  }

  Future<String> _openMarket(BuildContext ui, NavigatorState nav, String marketId, String category) async {
    var opened = false;
    await _deps.openMarket(
      ui,
      marketId,
      initialCategory: category,
      push: (screen) async {
        opened = true;
        _push(nav, (_) => screen);
      },
    );
    return opened ? 'OK' : 'AVA_NAV_GATE_CLOSED';
  }

  Future<String> _openRestaurant(BuildContext ui, NavigatorState nav, String restaurantId, String? itemId) async {
    var opened = false;
    await openRestaurantChecked(
      ui,
      restaurantId,
      source: 'ai',
      load: _deps.loadRestaurant,
      // Дарвоза юқорида текширилди ([_gateOpen]) — сервер синовчи текшируви иккинчи марта чақирилмайди.
      canOpenModule: () async => true,
      push: (screen) {
        opened = true;
        final s = screen is RestaurantScreen && itemId != null
            ? RestaurantScreen(restaurant: screen.restaurant, focusItemId: itemId)
            : screen;
        _push(nav, (_) => s);
      },
    );
    return opened ? 'OK' : 'AVA_NAV_NOT_FOUND';
  }

  /// «Уста чақириш» сўров формаси (бош саҳифа `_openDemandComposer` нинг ўша шартлари): манзил координатаси
  /// шарт; матн бўлса — мавжуд Intent Router (ядрога уланган модул бўлса олдиндан тўлдирилади).
  Future<String> _openDemandComposer(BuildContext ui, NavigatorState nav, String phone, String? text) async {
    final address = await _load(() => _deps.loadUserAddress(phone));
    if (!ui.mounted) return 'AVA_NAV_UNMOUNTED';
    final point = demandPointFromAddress(address);
    if (point == null) {
      _deps.showMessage(ui, 'intent_need_address');
      unawaited(_deps.openProfile(ui));
      return 'AVA_NAV_NEED_ADDRESS';
    }
    IntentResult? intent;
    if (text != null) {
      try {
        final r = await _deps.detectIntent(text);
        if (r.opensCoreFlow && kDemandUiAdapters.containsKey(r.module)) intent = r;
      } catch (e) {
        debugPrint('[AvaNavigator] AVA_NAV_INTENT_FAILED: $e');
      }
    }
    final adapter = kDemandUiAdapters[intent?.module ?? DemandModule.service];
    if (adapter == null || !ui.mounted) return 'AVA_NAV_NOT_FOUND';
    return _push(
      nav,
      (_) => DemandComposerScreen(
        adapter: adapter,
        repository: DemandRepository(),
        intent: intent,
        initialLocation: point,
      ),
    );
  }

  /// Маҳаллий такси: ФАҚАТ мавжуд, шу фойдаланувчининг сафари (бош саҳифа `_openActiveOrder` йўли):
  /// қабул қилинган → сафар экрани; муддати ўтмаган қидирув → шу сафар id си билан қидирув экрани
  /// (янги сафар ЯРАТИЛМАЙДИ); тугаган → модул экрани.
  Future<String> _openLocalTrip(BuildContext ui, NavigatorState nav, String tripId, String phone) async {
    final trip = await _load(() => _deps.loadTrip(tripId));
    if (!ui.mounted) return 'AVA_NAV_UNMOUNTED';
    if (trip == null || trip.taxiType != 'local' || !isSameUser(trip.userPhone, phone)) return _notFound(ui);
    if (trip.status == 'accepted') {
      return _push(nav, (_) => LocalTaxiActiveTripScreen(tripId: trip.id));
    }
    if (trip.isActiveSearchOffer && trip.id.isNotEmpty) {
      return _push(
        nav,
        (_) => SearchingScreen(from: trip.fromAddr, to: trip.toAddr, taxiType: 'local', tripId: trip.id),
      );
    }
    return _push(nav, (_) => const LocalTaxiScreen());
  }
}
