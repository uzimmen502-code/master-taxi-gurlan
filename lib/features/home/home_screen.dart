import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_share.dart';
import '../../core/geo/geo_context.dart';
import '../../core/geo/geo_selector.dart';
import '../../core/geo/location_area_service.dart';
import '../../core/geo/location_permission_prompt.dart';
import '../../core/l10n/l10n_extension.dart';
import '../../core/service_config_holder.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/payment_provider_launcher.dart';
import '../../l10n/app_localizations.dart';
import '../../models/home_module.dart';
import '../../models/user_model.dart';
import '../../models/home_ticker_ad.dart';
import '../../models/platform_product.dart';
import '../../models/realty_listing.dart';
import '../../repositories/platform_products_repository.dart';
import '../../repositories/rides_repository.dart';
import '../../repositories/user_repository.dart';
import '../../repositories/news_repository.dart';
import '../deal_chat/data/deal_chat_repository.dart';
import '../../repositories/home_ticker_repository.dart';
import '../../shared/widgets/no_internet_banner.dart';
import '../customer_confirm/widgets/customer_confirm_banner.dart';
import 'widgets/home_top_carousel.dart';
import '../../core/widgets/zone_gate.dart';
import '../ads/screens/cheap_products_screen.dart';
import '../profile/screens/news_hub_screen.dart';
import '../tv_market/screens/tv_publish_screen.dart';
import 'widgets/ava_bottom_nav.dart';
import 'widgets/ava_tab_shell.dart';
import 'widgets/ava_top_bar.dart';
import '../bread/screens/bread_screen.dart';
import '../carpet_wash/screens/carpet_wash_screen.dart';
import '../dating/dating_telegram_bot.dart';
import '../ev_charging/screens/ev_charging_map_screen.dart';
import '../agro_pickup/screens/milk_pickup_screen.dart';
import '../incentives/incentive_offers_flow.dart';
import '../oil_change/screens/oil_change_home_screen.dart';
import '../restaurants/data/restaurants_repository.dart';
import '../restaurants/screens/restaurant_order_screen.dart';
import '../restaurants/screens/restaurant_screen.dart';
import '../restaurants/screens/restaurants_list_screen.dart';
import '../ads/widgets/platform_market_card.dart' show openPlatformProductDetail;
import '../wholesale/models/wholesale_product.dart';
import '../wholesale/open_wholesale_seller.dart';
import '../wholesale/screens/wholesale_market_screen.dart';
import 'screens/courier_services_hub_screen.dart';
import '../yuk_intercity/screens/yuk_intercity_screen.dart';
import '../yuk_local/screens/yuk_local_screen.dart';
import '../../models/driver_roles.dart';
import 'widgets/active_roles_strip.dart';
import '../courier/screens/courier_screen.dart';
import '../../repositories/courier_capability_repository.dart';
import '../courier/widgets/courier_apply_flow.dart';
import 'widgets/work_roles_sheet.dart';
import '../../services/user_audience.dart';
import '../driver_hub/open_driver_work.dart' show openDriverWork, runDriverWorkChoice;
import '../assistant/assistant_entry.dart';
import '../assistant/floating/ava_bubble_controller.dart' show AvaBubbleController, AvaBubbleModules, AvaBubbleScope;
import '../assistant/floating/ava_bubble_messages.dart' show AvaBubbleHello, AvaHelloStore;
import '../assistant/floating/ava_bubble_overlay.dart' show avaBubbleRestRect;
import '../assistant/floating/ava_quick_sheet.dart' show openAvaBubbleAssistant;
import '../assistant/digest/ava_digest_hub.dart';
import '../assistant/digest/ava_digest_model.dart';
import '../assistant/digest/ava_digest_repository.dart' show AvaDigestRepository;
import '../assistant/tour/ava_tour_model.dart';
import '../assistant/tour/ava_tour_overlay.dart';
import '../favorites/screens/favorites_screen.dart' show FavoritesScreen;
import '../my_shop/screens/shop_stats_screen.dart' show ShopStatsScreen;
import '../splash_ad/splash_ad_purchase_service.dart' show AdPlacementIds, SplashAdPurchaseService;
import '../demand_offer/data/demand_repository.dart';
import '../demand_offer/presentation/activity/demand_activity_entry.dart'
    show kDemandUiAdapters;
import '../demand_offer/presentation/demand_composer/demand_composer_screen.dart';
import '../demand_offer/ui_adapters/demand_ui_adapter.dart' show IntentResult;
import 'home_intent_router.dart';
import '../book/screens/ava_book_screen.dart';
import '../restaurants/merchant/restaurant_entry_flow.dart';
import '../restaurants/open_restaurant_checked.dart';
import '../../repositories/driver_repository.dart';
import '../intercity_taxi/driver/intercity_driver_resume.dart';
import '../intercity_taxi/passenger/screens/intercity_taxi_screen.dart';
import '../../models/job_ad.dart';
import '../jobs/screens/jobs_screen.dart';
import '../factories/screens/factories_screen.dart';
import '../tutors/open_tutors.dart';
import '../supermarket/partner/sm_partner_screen.dart' show SmPartnerScreen;
import '../vacancies/screens/vacancies_screen.dart';
import '../vacancies/screens/vacancy_detail_screen.dart';
import '../vacancies/screens/vacancy_form_screen.dart';
import '../local_taxi/passenger/screens/local_taxi_active_trip_screen.dart';
import '../local_taxi/passenger/screens/local_taxi_screen.dart';
import '../local_taxi/passenger/screens/searching_screen.dart';
import '../marshrut/passenger/screens/marshrut_accepted_screen.dart';
import '../marshrut/passenger/screens/marshrut_taxi_screen.dart';
import '../profile/screens/profile_screen.dart';
import '../profile/screens/wallet_screen.dart';
import '../relatives/screens/relatives_screen.dart';
import 'controllers/active_orders_controller.dart';
import 'controllers/home_controller.dart';
import 'controllers/home_unread_badge.dart';
import 'home_services_catalog.dart';
import 'widgets/home_services_olx_row.dart';
import 'widgets/active_order_card.dart';
import 'home_directions.dart' show kHomeAllServicesTitleKey;
import 'home_module_gate.dart';
import 'home_modules_catalog.dart';
import '../../models/search_index_entry.dart';
import 'widgets/all_services_screen.dart';
import 'widgets/home_alive_background.dart';
import 'widgets/home_global_search.dart';
import 'widgets/home_lazy.dart';
import 'widgets/wallet_card.dart';
import '../realty/screens/realty_detail_screen.dart';
import '../realty/screens/realty_screen.dart';
import '../my_shop/pending_shop_link.dart';
import '../invite_bonus/data/invite_claim.dart';
import '../invite_bonus/data/invite_link_cache.dart';
import '../invite_bonus/data/pending_invite_code.dart';
import '../invite_bonus/widgets/invite_share_sheet.dart';
import '../relatives/data/pending_tree_invite.dart';
import '../tv_market/models/tv_shop.dart';
import '../tv_market/repositories/tv_shop_repository.dart';
import '../tv_market/screens/tv_market_feed_screen.dart';
import '../tv_market/screens/tv_shop_item_detail_screen.dart';
import '../factories/open_business_page.dart';
import 'widgets/home_ads_section.dart';
import '../business_map/screens/business_map_screen.dart';
import '../business_map/screens/my_businesses_screen.dart';
import '../my_shop/my_shop_presence.dart';
import '../my_shop/my_shop_entry.dart' show openNewProduct;
import '../my_shop/open_my_shop.dart';
import '../ads/utils/aralash_feed_cache.dart' show AralashFeedCache;
import 'widgets/home_markets_block.dart';
import 'widgets/home_market_section.dart';
import 'widgets/home_ev_section.dart';
import 'widgets/home_business_section.dart';
import 'widgets/home_avagram_section.dart';
import 'widgets/home_restaurants_section.dart';
import '../ads/models/ad_model.dart';
import '../wholesale/screens/wholesale_product_detail_screen.dart';
import 'widgets/home_lite_cards.dart';
import 'widgets/home_ads_services_cards.dart';
import 'widgets/home_travel_tickets.dart' show HomeTravelTicketsOpeners;
import 'widgets/ava_section.dart' show kHomeSectionGap;
import 'widgets/home_ad_carousel.dart';
import '../ad_center/ad_center_screen.dart' show AdCenterScreen, AdPlacementKind;
import '../ad_center/home_banner_paid.dart' show HomeBannerPaidAd, HomeBannerPaidRepository;
import '../profile/screens/user_info_screen.dart' show openUserInfoScreen;
import '../profile/widgets/birth_date_required_prompt.dart' show showBirthDateRequiredDialog;
import 'widgets/home_dating_section.dart' show DatingViewerAccess, datingViewerAccess, datingGridTileVisible;
import 'widgets/service_spotlight_item.dart';
import '../restaurants/domain/restaurants_access.dart';
import '../markets/open_market.dart';
import '../gold_market/open_gold_market.dart' show openGoldMarket;
import '../supermarket/screens/supermarket_home_screen.dart' show openSupermarket;
import '../supermarket/screens/sm_food_city_screen.dart' show openFoodCity;
import '../supermarket/screens/sm_group_entry_screen.dart' show openSmGroupDirect;
import '../supermarket/domain/sm_taxonomy.dart' show SmGroup;
import '../relatives/widgets/family_prompt.dart' show maybeShowFamilyPrompt;
import '../supermarket/data/holiday_repository.dart' show holidayMarketCached;
import '../supermarket/data/sm_basket_birthdays.dart' show loadSmBasketBirthdays;
import '../supermarket/domain/sm_basket.dart' show smBasketBirthdayMode;
import '../supermarket/domain/sm_holiday.dart' show smTashkentDate;
import '../supermarket/screens/sm_holiday_screen.dart' show openHolidayMarketTarget;
import '../supermarket/domain/sm_holiday.dart' show relativesBonusProgress;
import 'controllers/home_card_hints.dart';
import 'controllers/home_holiday_cards.dart';
import '../markets/data/market_taxonomy_repository.dart';
import '../markets/domain/market_taxonomy.dart';
import '../markets/screens/market_screen.dart';
import 'home_market_nav.dart';
import 'home_strip_mix.dart' show HomeRealtyFeed;
import 'create_sheet_loop.dart';

// ─── Design tokens ───────────────────────────────────────────────────────────
// Эски пастки меню ранглари (`_headerBorder`, `_brandGreen`,
// `_inactiveTab`) билан бирга олиб ташланди — янги `AvaBottomNav`
// токенлардан фойдаланади. Фон — `context.ava.bg` (эга 2026-11-20: қоронғи палитрага тайёр).

/// Юқори қатор → «ҳамён / сариқ баннер» жойи орасидаги масофа, px (эга, 2026-10-26).
/// Аввалги экранга мослашувчи `_sectionGap` (6–10 px) ва `_homeUiScale` фақат шу ерда ишлатиларди — олиб ташланди.
const double kHomeWalletTickerGap = 2;

/// Эга жавобини кутаётган ёқиш/ўчириш нуқталари (2026-11-20) — битта қийматни ўзгартириш кифоя.
/// Пастдаги «Янги эълонлар» тасмаси (карточкадан ташқари) — эга 2026-11-20: карточка ҳам, тасма ҳам қолади.
const bool kHomeShowNewAdsStrip = true;

/// Кафе-ресторанлар тасмаси (карточкадан ташқари) — эга 2026-11-20: «б» варианти, бор.
const bool kHomeShowRestaurantsStrip = true;

String _todayText(BuildContext context) {
  final now = DateTime.now();
  final d = now.day.toString().padLeft(2, '0');
  final m = now.month.toString().padLeft(2, '0');
  return context
      .tr('home_date_today')
      .replaceAll('{day}', d)
      .replaceAll('{month}', m)
      .replaceAll('{year}', '${now.year}');
}

/// Бош саҳифа — янги дизайн тизими.
///
/// Тартиби: юқори қатор (AVA + ҳудуд) · фаол буюртма карточкаси ·
/// ҳамён банери (12 с), кейин шу жойда сариқ банер · асосий ўтишлар · универсал қидирув · 2–11-бўлимлар ·
/// пастки меню. Ҳар бўлим `AvaSection` устига қурилган, шунинг учун
/// юкланиш / бўш / хатолик ҳолатлари бир хил.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => HomeController()),
        ChangeNotifierProvider(
          create: (ctx) => ActiveOrdersController(
            rides: ctx.read<RidesRepository>(),
            // Кафе-ресторан буюртмаси ҳам «фаол буюртма» карточкасида (эга 2026-11-29).
            restaurantOrders: (uid) => RestaurantsRepository().watchMyActiveOrders(uid),
          ),
        ),
      ],
      child: const _HomeView(),
    );
  }
}

class _HomeView extends StatefulWidget {
  const _HomeView();

  @override
  State<_HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<_HomeView> {
  StreamSubscription<void>? _promoSub;
  VoidCallback? _configListener;
  String? _lastAppliedServiceAreaId;
  Timer? _deferredBootstrapTimer;
  DateTime? _lastDeferredBootstrapAt;

  /// «Хабарлар» таби белгиси (ўқилмаган хабарлар). Телефон кечроқ тайёр
  /// бўлади, шунинг учун оқим `build`да телефон пайдо бўлганда уланади.
  late final HomeUnreadBadge _unread;
  String _unreadPhone = '';
  bool _incentiveFlowStarted = false;

  // ─── Биринчи очилиш навбати (эга 2026-12-17) ───────────────────────────────
  // Мавжуд биринчи очилиш ойналари (жойлашув рухсати, оилавий таклиф, рағбат) ўз вақтида ишлайверади; тур
  // ([_runFirstOpenSequence]) улар ва splash тугагунча кутади — устма-уст чиқмайди. Эски фойдаланувчига тўсувчи
  // «ёш ва жинс» ойнаси ЙЎҚ (эга 2026-12-17, якуний «(б)»).
  Future<void>? _locationAsk;
  Future<void>? _familyPrompt;
  final Completer<void> _incentiveDone = Completer<void>();
  bool _firstOpenStarted = false;

  /// Вебда кўриш учун (`?ava_preview=tour`) — фақат веб; турни ҳар сафар очади, бир марталик белги ёзилмайди.
  static String get _webPreview => kIsWeb ? (Uri.base.queryParameters['ava_preview'] ?? '') : '';

  // ─── Тур (эга 2026-12-17) ──────────────────────────────────────────────────
  /// Тур очиқ — одамчалар анимацияси тўхтайди (прототип қоидаси), қайта очилмайди.
  final _tourActive = ValueNotifier<bool>(false);

  /// Одамчалар анимацияси тўхташи: қидирув натижалари очиқ ЁКИ тур очиқ.
  final _crowdPaused = ValueNotifier<bool>(false);

  /// ① қадамда тепа карусел ҳамён слайдида ушлаб турилади ([HomeTopCarousel.hold]).
  final _tourWalletHold = ValueNotifier<bool>(false);

  /// Тур v2 ⑥ «Бизнесингизни танитинг» бети: тепа карусел «Реклама бериш» слайдида ушлаб турилади.
  final _tourAdHold = ValueNotifier<bool>(false);

  /// Тур ёритадиган ҲАҚИҚИЙ бўлимлар (ўлчами `findRenderObject` орқали; бошқа қадамлар мавжуд ValueKey бўйича).
  final _tourCarouselKey = GlobalKey(debugLabel: 'tour_carousel');
  final _tourMarketsKey = GlobalKey(debugLabel: 'tour_markets');
  final _tourServicesKey = GlobalKey(debugLabel: 'tour_services');
  final _tourTransportKey = GlobalKey(debugLabel: 'tour_transport');

  void _syncCrowdPaused() => _crowdPaused.value = _searchResultsOpen.value || _tourActive.value;

  /// Тортиб янгилаш ҳисоблагичи: ошса, бўлимлар қайта яратилади ва ўз
  /// маълумотини қайта сўрайди (қаранг: [_refreshHome]).
  int _refreshEpoch = 0;

  /// Тепа карусел (эга 2026-11-30): ҳамён — биринчи слайд, очилганда 12 с. Ҳамён/профилдан қайтганда шу ҳисоблагич
  /// ошади — карусел ҳамёнга қайтиб яна 12 с кўрсатади (хизматдан қайтганда — йўқ, аввалги қоида).
  int _walletReveal = 0;

  // ─── Тингловчилар ҳаёти (эга 2026-12-19 «розиман тузат», аудит A2-02) ────────────────────────────────────────
  /// «Бош» таби фойдаланувчига кўринадими ([HomeLiveProbe]): `users/{uid}`, тепа банер матнлари ва фаол буюртма
  /// тингловчилари фақат шунда очиқ; бошқа таб / устида саҳифа / илова фонда — [kHomeLivePauseGrace]дан кейин
  /// ёпилади, қайтганда бир марта қайта уланади.
  final _homeLive = ValueNotifier<bool>(true);

  /// Илова (бу саҳифа) кўринадими — табдан қатъи назар: «Хабарлар» белгиси пастки менюда бошқа табларда ҳам
  /// кўринади, шунинг учун у фақат устида саҳифа ёки илова фонда бўлганда тўхтайди.
  final _appLive = ValueNotifier<bool>(true);

  /// Скролл/ўлчам ўзгарди — пастдаги бўлимлар кўринишга яқинлашдими ([HomeLazyStartMixin]).
  final _lazyRecheck = HomeLazyRecheck();

  void _onHomeLiveChanged() {
    if (!mounted) return;
    context.read<ActiveOrdersController>().setLive(_homeLive.value);
  }

  @override
  void initState() {
    super.initState();
    final news = context.read<NewsRepository>();
    _unread = HomeUnreadBadge(
      watch: ({required userId, required audiences}) =>
          homeLiveStream(() => news.watchUnreadTotal(userId: userId, audiences: audiences), _appLive),
      audience: UserAudience.current,
      // «Буюртма чатлари»даги ўқилмаганлар ҳам белгига қўшилади (эга, 2026-11-01).
      watchExtra: (uid) => homeLiveStream(() => _dealRepo().watchUnreadTotal(canonicalPhoneId(uid)), _appLive),
    );
    _homeLive.addListener(_onHomeLiveChanged);
    _configListener = () {
      if (!mounted) return;
      setState(() {});
      // Модул дарвозаси ўзгарса — «Кафе-ресторанлар» картаси қайта ҳал қилинади.
      unawaited(_resolveRestaurantsCard());
      unawaited(_resolveHolidayCards());
      // Эга 2026-12-06: суғурта модули фаол туман бўйича — туман алмашса сервер ҳолати шу туман учун (кеш калити туманли,
      // ўзгармаган бўлса callable йўқ).
      unawaited(_resolveInsuranceCard());
      // Эга 2026-11-29: фаол ҳудуд (тепа қатор) ўзгарса — тепа банер пуллик рекламаси шу ҳудуд учун қайта ўқилади.
      if (_tickerAreaKey != _activeAreaKey()) unawaited(_refreshTickerPaid());
    };
    ServiceConfigHolder.revision.addListener(_configListener!);
    GeoContext.revision.addListener(_configListener!);
    // Android App Link (`/s/<id>`) илова очиқ турганда келди — шу ерда очилади (cold start — пастдаги post-frame).
    PendingShopLink.arrivals.addListener(_onShopLinkArrived);
    // Шажара таклифи (`/i/<token>`, Install Referrer `ava_inv`) — «Ҳа, бу менман» экрани (S2).
    PendingTreeInvite.arrivals.addListener(_onTreeInviteArrived);
    // «Таклиф бонуси» (эга 2026-12-26): кеш янгиланса карточка қайта чизилади; илова очиқ турганда таклиф коди келса
    // (`/r/<code>`) — серверга юборилади (экран очилмайди).
    InviteLinkCache.current.addListener(_onInviteLinkChanged);
    PendingInviteCode.arrivals.addListener(_onInviteCodeArrived);
    // Тур (эга 2026-12-17): одамчалар тур пайтида тўхтайди; «Иловани таништир» сўрови ([AvaTourHub.request]).
    _searchResultsOpen.addListener(_syncCrowdPaused);
    _tourActive.addListener(_syncCrowdPaused);
    AvaTourHub.requests.addListener(_onTourRequested);
    // «Бугун AVA'да» (эга 2026-12-17): тур тугагач карточка; дайжест амаллари — шу саҳифанинг мавжуд йўллари.
    AvaTourHub.afterFinish = _afterTourFinish;
    AvaDigestHub.viewer = _digestViewer;
    AvaDigestHub.homeRunner = _runDigestAction;
    AvaDigestHub.available = _digestAvailable;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ServiceConfigHolder.bootstrap());
      // Дўкон ҳаволаси (веб `/?shop=<id>` ёки Android App Link `/s/<id>`) билан очилган бўлса — шу дўкон.
      unawaited(PendingShopLink.openIfAny(context));
      unawaited(PendingTreeInvite.openIfAny(context));
      // Фаол буюртма топилганда АВТОМАТИК кузатиш экранига ўтиш олиб
      // ташланди (эга қарори) — энди `ActiveOrderCard` кўринади ва ўтиш
      // фойдаланувчи босганда бўлади. Push орқали келган «сафар қабул
      // қилинди» йўли тегилмади: `push_navigation` ўзи `LocalTaxiScreen`
      // га ўтади ва `resume_local_trip_id` ни ўша экран ишлатади.
      final c = context.read<HomeController>();
      _promoSub = c.onAgroPromo.listen(_showAgroPromo);
      // Телефон рақами HomeController'да кечроқ (асинхрон) юкланади — шундан кейин телефонга боғлиқ карточкалар
      // қайта текширилади (bug 2026-11-30: суғурта карточкаси рақам бўш пайтда «ёпиқ» деб қолиб кетарди).
      _homePhone = c.phone;
      _homeCtrl = c..addListener(_onHomeControllerChanged);
      // «Таклиф бонуси»: сақланган таклиф коди (бўлса) ва ўз ҳаволам ҳолати — кутдирмайди, хато кўрсатилмайди.
      _syncInviteBonus(c.phone);
      unawaited(IntercityDriverResume.tryResumeOnAppLaunch(context));
      unawaited(_checkLocationSuggestion());
      unawaited(_locationAsk = _askLocationOnce());
      unawaited(_refreshDriverRoles());
      unawaited(_refreshShopPresence());
      unawaited(_resolveAiChatGate());
      unawaited(_resolveRestaurantsCard());
      unawaited(_resolveHolidayCards());
      unawaited(_adFeed.refresh());
      unawaited(_refreshTickerPaid());
      unawaited(_resolveInsuranceCard());
      // Эга 2026-11-28 (I): турмуш ўртоғи / қариндошлар таклифи — бир марта, дастур фаол бўлса.
      unawaited(_familyPrompt = maybeShowFamilyPrompt(context));
      // Эга 2026-12-17: тур (бир марта) — юқоридаги ойналардан КЕЙИН.
      unawaited(_runFirstOpenSequence());
    });
  }

  /// Биринчи очилиш навбати (эга 2026-12-17): splash ёпилгач ва мавжуд ойналар (жойлашув рухсати, оилавий таклиф,
  /// рағбат) тугагач — тур (бир марта). Ҳар қадамдан олдин бош саҳифа «бўш» бўлишини кутади ([_waitHomeIdle]):
  /// устида ойна/саҳифа йўқ, «Бош» таби, splash ёпиқ.
  Future<void> _runFirstOpenSequence() async {
    if (_firstOpenStarted) return;
    _firstOpenStarted = true;
    try {
      await _waitHomeIdle();
      await Future.wait<void>([
        if (_locationAsk != null) _locationAsk!,
        if (_familyPrompt != null) _familyPrompt!,
      ].map((f) => f.catchError((Object _) {})));
      // Рағбат оқими телефон тайёр бўлганда бошланади (build) — рўйхатдан ўтган бўлса, тугашини кутамиз.
      if ((await _registeredUid()).length >= 9) {
        await _incentiveDone.future.timeout(const Duration(seconds: 20), onTimeout: () {});
      }
      await _waitHomeIdle();
      if (!mounted) return;
      final tour = await _maybeAutoStartTour();
      // «Бугун AVA'да» — турдан КЕЙИН (тур тугаса [_afterTourFinish] аллақачон кўрсатган — сессия белгиси).
      final digest = await _maybeShowDigest();
      // Эга 2026-12-19: тур ҳам, дайжест карточкаси ҳам чиқмаган совуқ очилишда — робот саломлашиш балони.
      if (!tour && !digest && mounted) await _requestHello();
    } catch (e) {
      debugPrint('[Home] FIRST_OPEN_SEQUENCE_FAILED: $e');
    }
  }

  // ─── «Бугун AVA'да» (эга 2026-12-17) ─────────────────────────────────────────

  Future<void> _afterTourFinish(BuildContext _) => _maybeShowDigest();

  /// Карточка қоида бўйича (1–7 кун — ҳар очилишда; 8-кундан — кунига бир марта). Бош саҳифа бўш бўлгач (биринчи
  /// очилиш ойналари билан тўқнашмайди). Вебда `?ava_preview=digest&day=N` — намуна, ёзувсиз. `true` — карточка
  /// кўрсатилди.
  Future<bool> _maybeShowDigest() async {
    try {
      await _waitHomeIdle();
      if (!mounted) return false;
      final preview = _webPreview == 'digest';
      final day = int.tryParse(kIsWeb ? (Uri.base.queryParameters['day'] ?? '') : '');
      final tourDone = preview || await const AvaTourStore().done();
      if (!mounted) return false;
      return await maybeShowAvaDigestCard(
        context,
        preview: preview,
        previewDay: preview ? (day != null && day > 0 ? day : 1) : null,
        onTour: tourDone ? null : AvaTourHub.request,
      );
    } catch (e) {
      debugPrint('[Home] DIGEST_OPEN_FAILED: $e');
      return false;
    }
  }

  /// Совуқ очилишдаги робот саломи (эга 2026-12-19): робот ўчиқ — йўқ; исм — рўйхатдан ўтганга; «Сиз учун N та
  /// янгилик» — қурилмадаги бугунги дайжест кэшидан (янги ўқиш йўқ), бўлмаса «Бугун нима арзон…».
  Future<void> _requestHello() async {
    if (!AvaBubbleController.instance.robotEnabled) return;
    final viewer = _digestViewer();
    final news = await AvaDigestRepository().cachedNewsTotal(districtId: GeoContext.active.districtId);
    // Эга 2026-12-23: шу куни қайта очилганда тўлиқ салом такрорланмайди (қурилмадаги ёзув, [avaHelloPlan]).
    final plan = await const AvaHelloStore().planAndRecord(newsNow: news);
    if (!mounted) return;
    AvaBubbleHello.request(
      firstName: viewer.registered ? viewer.firstName : '',
      news: news,
      kind: plan.kind,
      since: plan.since,
    );
  }

  AvaDigestViewer _digestViewer() {
    final home = context.read<HomeController>();
    final phone = phoneDigits(home.phone);
    final u = _user;
    return AvaDigestViewer(
      phone: phone.length >= 9 ? canonicalPhoneId(phone) : '',
      firstName: avaTourFirstName(_viewerName(u, home)),
      profile: AvaDigestProfile(
        gender: u != null && u.genderSet ? u.gender : '',
        age: u == null ? null : ageFromBirthDate(u.birthDate),
        hasCar: u?.hasCar ?? false,
      ),
      // «Кун имконияти» 2–7-кун (эга 2026-12-19): илова аллақачон биладиган ҳолатлар — янги ўқиш йўқ.
      hasShop: _shop.any,
      isDriver: _driverRoles.isDriver,
    );
  }

  /// Бош саҳифа устидаги саҳифаларни ёпади (бош саҳифанинг ўзи қолади).
  void _popToHome() {
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) Navigator.of(context).popUntil((r) => r == route);
  }

  /// Бош экран қидирув майдони (2-кун «Қидириш» хабари шу ерга фокус беради).
  final _searchFocus = FocusNode(debugLabel: 'home_search');

  AvaCreateGates _createGates() => AvaCreateGates.compute(
        statusOf: ServiceConfigHolder.statusOf,
        isWeb: kIsWeb,
        hasShop: _shop.any,
        aiChatOpen: AssistantChatGate.open,
      );

  /// Таклиф шу ҳудудда кўрсатиладими: «＋» банди яширин ёки вебда ишламайди — йўқ; Иш панели тури — модул кўринмаса
  /// йўқ; навигатор нишони — модули кўринмаса йўқ.
  bool _digestAvailable(AvaDigestAction a) {
    switch (a.kind) {
      case 'create':
        final action = AvaCreateAction.values.where((x) => x.name == a.id).firstOrNull;
        if (action == null) return false;
        final gates = _createGates();
        return !gates.hidden.contains(action) && gates.locked[action] != AvaRowLock.appOnly;
      case 'work':
        if (a.id == 'hub') return const ['intercity', 'local_taxi', 'marshrut'].any(ServiceConfigHolder.isVisible);
        return ServiceConfigHolder.isVisible(a.id == 'intercity' ? 'intercity' : 'local_taxi');
      case 'screen':
        return a.id != 'sell' || ServiceConfigHolder.isVisible('cheap_products_home');
      case 'nav':
        final module = switch (a.id) {
          'vacancies.home' => 'jobs',
          'wholesale.home' => 'wholesale_market',
          _ => '',
        };
        return module.isEmpty || ServiceConfigHolder.isVisible(module);
      default:
        return true;
    }
  }

  /// Дайжест амаллари — «＋» менюси, Иш панели ва бош саҳифа бўлимлари билан БИР ХИЛ йўллар (дарвоза, телефон).
  Future<void> _runDigestAction(BuildContext ctx, AvaDigestAction a) async {
    if (!mounted) return;
    final phone = canonicalPhoneId(context.read<HomeController>().phone);
    final hasPhone = phoneDigits(phone).length >= 9;
    switch (a.kind) {
      case 'create':
        final action = AvaCreateAction.values.where((x) => x.name == a.id).firstOrNull;
        if (action == null) return;
        await _runCreateAction(action, _createGates(), hasPhone: hasPhone);
      case 'work':
        if (!hasPhone) {
          needPhoneForAction(context);
          return;
        }
        // «Иш панели» (2–7-кун машина эгаси хабари) — ＋ → «Ҳайдовчи бўлиш» билан бир хил.
        if (a.id == 'hub') {
          await _runCreateAction(AvaCreateAction.driver, _createGates(), hasPhone: hasPhone);
          return;
        }
        final choice = a.id == 'intercity' ? WorkChoice.intercity : WorkChoice.local;
        final module = choice == WorkChoice.intercity ? 'intercity' : 'local_taxi';
        if (!HomeModuleGate.canOpen(module)) {
          HomeModuleGate.onTapBlocked(context, module);
          return;
        }
        if (!_driverRolesLoaded) await _refreshDriverRoles();
        if (!mounted) return;
        await _runWorkChoice(choice, _driverRoles);
      case 'tile':
        // «AVA ёрдамчиси» (эга 2026-12-23): бош саҳифа плиткасининг ЎЗ босилиши (дарвоза, телефон, ёш текшируви —
        // курьер, Хитой, танишув каби мураккаб кириш йўллари нусхаланмайди). Плитка шу ҳудудда йўқ — мавжуд хабар.
        final tile = _catalogById()[a.id];
        if (tile == null) {
          HomeModuleGate.onTapBlocked(context, a.id);
          return;
        }
        tile.onTap();
      case 'screen':
        switch (a.id) {
          case 'favorites':
            await _push(const FavoritesScreen());
          case 'shop_stats':
            if (!hasPhone) {
              needPhoneForAction(context);
              return;
            }
            await _push(ShopStatsScreen(phone: phone));
          case 'relatives_dates':
            await _openGated('circles', const RelativesScreen());
          case 'relatives_message':
            await _openGated('circles', RelativesScreen(openMessages: true, openMessageId: a.params['messageId']));
          case 'business_map':
            await _openGated('business_map', const BusinessMapScreen());
          case 'factories':
            await _openGated('business_map', const FactoriesScreen());
          // «Кун имконияти» 2–7-кун (эга 2026-12-19): қидирув қатори, тур ③ амали, якундаги йўналиш танлови.
          // Қидирув ва танлов — бош саҳифанинг ўзида (тўлиқ «Бугун AVA'да» экранидан чақирилса — аввал бош саҳифага).
          case 'search':
            _popToHome();
            await _tourScrollTo(AvaTourTarget.search);
            if (mounted) _searchFocus.requestFocus();
          case 'sell':
            await _runTourTarget(AvaTourCtaTarget.marketProduct);
          case 'tour_choice':
            _popToHome();
            await _waitHomeIdle();
            if (mounted) await _startTour(atFinale: true);
        }
    }
  }

  // ─── Тур v2: иловани жонли таништириш (эга 2026-12-19; v1 — 2026-12-15/17) ─────

  /// Бир марта ўзи: биринчи очилишда ва эски фойдаланувчига янгиланишдан кейин ([shouldAutoShowAvaTour], битта
  /// белги). Вебда `?ava_preview=tour` — ҳар сафар, қурилмага ҳеч нарса ёзилмайди. `true` — тур кўрсатилди (шу
  /// очилишда саломлашиш балони чиқмайди).
  Future<bool> _maybeAutoStartTour() async {
    final preview = _webPreview == 'tour';
    if (preview) {
      await _startTour(preview: true);
      return true;
    }
    // Дайжест намунаси — турсиз (қурилмага «тур кўрилди» белгиси ҳам ёзилмайди).
    if (_webPreview == 'digest') return false;
    if (!shouldAutoShowAvaTour(seen: await const AvaTourStore().seen())) return false;
    if (!mounted) return false;
    await _startTour(auto: true);
    return true;
  }

  /// «Иловани таништир» сўрови ([AvaTourHub.request]) — бош саҳифа бўш бўлгач очилади.
  void _onTourRequested() {
    if (!mounted || _tourActive.value) return;
    unawaited(() async {
      if (_tab != AvaNavTab.home) _selectTab(AvaNavTab.home);
      await _waitHomeIdle();
      if (mounted) await _startTour();
    }());
  }

  /// Туманда кўринадиган бозор карточкалари (Супермаркетсиз) — ③ қадам шуларнинг биринчи 3 тасини ёритади.
  List<String> _tourMarketIds() => [
        for (final e in visibleHomeMarkets(HomeModuleGate.showInGrid))
          if (e.id != 'supermarket') e.id,
      ];

  /// Шу туманда кўринадиган жойлар: нишони йўқ бет (ва ҳамма бети йўқ қадам) турда ҳам йўқ — «② 2 / N» даги N шундан.
  Set<AvaTourTarget> _tourVisibleTargets({required bool robot}) {
    final transport = _transportCards().isNotEmpty;
    return {
      AvaTourTarget.search,
      if (HomeModuleGate.showInGrid('supermarket')) AvaTourTarget.supermarket,
      if (HomeModuleGate.showInGrid('wholesale_market')) AvaTourTarget.wholesale,
      if (_tourMarketIds().isNotEmpty) AvaTourTarget.markets,
      if (_adsServicesCards(_user).isNotEmpty) AvaTourTarget.services,
      if (transport) AvaTourTarget.ride,
      if (transport) AvaTourTarget.transport,
      AvaTourTarget.plus,
      AvaTourTarget.ad,
      AvaTourTarget.wallet,
      if (robot) AvaTourTarget.robot,
    };
  }

  /// Элементнинг экрандаги жойи (глобал). Бўлимлар — GlobalKey; карточкалар ва «＋» — мавжуд ValueKey'лар.
  Rect? _tourRectOf(AvaTourTarget t) {
    final markets = _tourMarketsKey.currentContext;
    switch (t) {
      case AvaTourTarget.search:
        return avaTourRectOf(_searchCeilingKey.currentContext);
      case AvaTourTarget.supermarket:
        return avaTourRectOfKey(markets, const ValueKey('home_lite_card_market_supermarket'));
      case AvaTourTarget.wholesale:
        return avaTourRectOfKey(markets, const ValueKey('home_lite_card_market_wholesale'));
      case AvaTourTarget.markets:
        return avaTourUnion([
          for (final m in _tourMarketIds().take(3)) avaTourRectOfKey(markets, ValueKey('home_lite_card_market_$m')),
        ]);
      case AvaTourTarget.services:
        return avaTourRectOf(_tourServicesKey.currentContext);
      case AvaTourTarget.ride:
        // Шаҳарлараро карточкаси; йўқ бўлса (модул ёпиқ) — «Транспорт ва логистика» бўлими.
        final section = _tourTransportKey.currentContext;
        return avaTourRectOfKey(section, const ValueKey('home_lite_card_intercity')) ?? avaTourRectOf(section);
      case AvaTourTarget.transport:
        return avaTourRectOf(_tourTransportKey.currentContext);
      case AvaTourTarget.plus:
        return mounted ? avaTourRectOfKey(context, const ValueKey('ava_nav_create')) : null;
      case AvaTourTarget.ad:
      case AvaTourTarget.wallet:
        // Тепа карусел: «Реклама бериш» — реклама слайдларида; ҳамён бетида карусел ҳамён слайдида ушлаб турилади.
        return avaTourRectOf(_tourCarouselKey.currentContext);
      case AvaTourTarget.robot:
        return null; // [AvaTourConfig.robotRect]
    }
  }

  /// Элементни кўринадиган жойга суриш: тепа карусел ва қидирув — тепага; бошқалари — тепа қатор остига. «＋» ва
  /// робот — сурилмайди.
  Future<void> _tourScrollTo(AvaTourTarget t) async {
    if (t == AvaTourTarget.plus || t == AvaTourTarget.robot || !mounted || !_homeScroll.hasClients) return;
    final pos = _homeScroll.position;
    double target;
    if (t == AvaTourTarget.wallet || t == AvaTourTarget.ad || t == AvaTourTarget.search) {
      target = pos.minScrollExtent;
    } else {
      final r = _tourRectOf(t);
      if (r == null) return;
      target = (pos.pixels + r.top - (MediaQuery.paddingOf(context).top + 64))
          .clamp(pos.minScrollExtent, pos.maxScrollExtent)
          .toDouble();
    }
    if ((target - pos.pixels).abs() < 1) return;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _homeScroll.jumpTo(target);
      return;
    }
    await _homeScroll.animateTo(target, duration: const Duration(milliseconds: 420), curve: Curves.easeInOutCubic);
  }

  /// ⑥ реклама тарифи жадвали: тепа банер тарифи (`splashAdGetPurchaseInfo`, жой `home_top_ticker`; «Реклама бериш»
  /// маркази билан бир манба) — туман / вилоят / республика. Хато ёки нарх йўқ — бўш (жадвалсиз матн; 9-банд:
  /// hardcode йўқ).
  Future<List<AvaTourTariffRow>> _tourAdTariff() async {
    try {
      final info = await SplashAdPurchaseService().getInfo(placement: AdPlacementIds.homeTopTicker);
      return avaTourTariffRows(
        available: info.available,
        levels: info.areaLevels,
        perDay: info.perDay,
        format: formatMoney,
      );
    } catch (e) {
      debugPrint('[Home] TOUR_AD_TARIFF_FAILED: $e');
      return const [];
    }
  }

  /// Варақ бандлари — бош экран/＋ менюсидаги ўша дарвоза: модул ёпиқ — банд йўқ («Тез кунда» — кўринади, босилса
  /// мавжуд хабар).
  Set<AvaTourSheetItem> _tourSheetItemsVisible() {
    final hidden = _createGates().hidden;
    final catalog = _catalogById();
    bool tile(String id) => HomeModuleGate.showInGrid(id) && catalog.containsKey(id);
    return {
      for (final i in AvaTourSheetItem.values)
        if (switch (i) {
          AvaTourSheetItem.service => !hidden.contains(AvaCreateAction.service),
          AvaTourSheetItem.vacancies || AvaTourSheetItem.hire => homeVacanciesCardVisible(HomeModuleGate.showInGrid),
          AvaTourSheetItem.tutor => !hidden.contains(AvaCreateAction.tutor),
          AvaTourSheetItem.homeCook => !hidden.contains(AvaCreateAction.homeCook),
          AvaTourSheetItem.taxi => tile('local_taxi'),
          AvaTourSheetItem.intercity => tile('intercity'),
          AvaTourSheetItem.marshrut => tile('marshrut'),
          AvaTourSheetItem.driver => const ['intercity', 'local_taxi', 'marshrut'].any(HomeModuleGate.showInGrid),
          AvaTourSheetItem.cargo => tile('yuk_local'),
          AvaTourSheetItem.courier => !hidden.contains(AvaCreateAction.courier),
        })
          i,
    };
  }

  /// Якундаги танлов — оқими шу ҳудудда бор бўлса (варақли танловлар — тур ўзи варақ бандлари бўйича текширади).
  bool _tourChoiceVisible(AvaTourPersona p) => switch (p) {
        AvaTourPersona.save => HomeModuleGate.showInGrid('supermarket'),
        AvaTourPersona.sell => HomeModuleGate.showInGrid('cheap_products_home'),
        AvaTourPersona.biz => _shop.any || HomeModuleGate.showInGrid('cheap_products_home'),
        AvaTourPersona.job || AvaTourPersona.car || AvaTourPersona.cust || AvaTourPersona.ai => true,
      };

  /// Турни очиш (ўзи, «Иловани таништир» ёки [atFinale] — «Бугун AVA'да» → «Йўналиш танлаш»: тўғридан-тўғри якун
  /// танлови). [auto] — бир марталик белги шу пайтда қўйилади (тур ёпилмай илова ўчса ҳам қайта ўзи чиқмайди).
  /// [preview] — веб кўриниши: қурилмага ҳеч нарса ёзилмайди.
  Future<void> _startTour({bool auto = false, bool preview = false, bool atFinale = false}) async {
    if (!mounted || _tourActive.value) return;
    if (_tab != AvaNavTab.home) _selectTab(AvaNavTab.home);
    final home = context.read<HomeController>();
    final registered = (await _registeredUid()).length >= 9;
    if (!mounted || _tourActive.value) return;
    final bubble = AvaBubbleController.instance;
    // Робот чегаралари (эга 2026-12-14): `ai_bubble` ёпиқ ёки фойдаланувчи ўчирган — роботсиз, ⑦ қадамсиз.
    final robot = bubble.robotEnabled;
    final steps = buildAvaTourSteps(_tourVisibleTargets(robot: robot));
    final sheetItems = _tourSheetItemsVisible();
    const store = AvaTourStore();
    if (auto && !preview) await store.markSeen();
    if (!mounted) return;
    _tourActive.value = true;
    // Тур бўлимларни ёритади — пастдаги тасмалар ҳам дарҳол юклансин, ёритиш пайтида жойлар силжимасин
    // (аввалгидек; эга 2026-12-19, [HomeLazyRecheck.forceAll]).
    _lazyRecheck.forceAll();
    debugPrint('[Home] tour start auto=$auto preview=$preview finale=$atFinale steps=${steps.length} '
        'pages=${steps.fold<int>(0, (n, s) => n + s.pages.length)} robot=$robot registered=$registered');
    final AvaTourOutcome outcome;
    try {
      outcome = await showAvaTour(
        context,
        AvaTourConfig(
          steps: steps,
          registered: registered,
          firstName: avaTourFirstName(_viewerName(_user, home)),
          robot: robot,
          rectOf: _tourRectOf,
          scrollTo: _tourScrollTo,
          robotRect: (size, padding) => avaBubbleRestRect(size, padding, right: bubble.onRight, dy: bubble.dy),
          adTariff: registered ? _tourAdTariff : null,
          onTarget: (t) {
            final hold = t == AvaTourTarget.wallet;
            if (hold && !_tourWalletHold.value && mounted) setState(() => _walletReveal++);
            _tourWalletHold.value = hold;
            _tourAdHold.value = t == AvaTourTarget.ad;
          },
          chipVisible: HomeModuleGate.showInGrid,
          sheetItemVisible: sheetItems.contains,
          choiceVisible: _tourChoiceVisible,
          startAtFinale: atFinale,
        ),
      );
    } finally {
      _tourWalletHold.value = false;
      _tourAdHold.value = false;
      _tourActive.value = false;
      _lazyRecheck.endForce();
    }
    final persona = outcome.persona;
    if (!preview) {
      if (persona != null) unawaited(store.savePersona(persona));
      if (outcome.completed && !atFinale) unawaited(store.markDone());
    }
    if (!mounted) return;
    // Якун / «Ўтказиб юбориш» / «×» — бош экран силлиқ тепага қайтади (2026-12-17 веб текшируви).
    if (outcome.returnsHomeToTop) unawaited(_tourScrollTo(AvaTourTarget.wallet));
    switch (outcome.end) {
      case AvaTourEnd.finished:
        // Танланган оқим очилади; ундан қайтгач — «Бугун AVA'да» (шу очилишда кўрсатилган бўлса — йўқ).
        final target = outcome.target;
        if (target != null) await _runTourTarget(target, item: outcome.item);
        if (mounted) await AvaTourHub.afterFinish?.call(context);
      case AvaTourEnd.cta:
        final target = outcome.target;
        if (target != null) await _runTourTarget(target, item: outcome.item);
      case AvaTourEnd.register:
        needPhoneForAction(context);
      case AvaTourEnd.later:
        if (robot) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(context.tr('tour_later_toast')),
            duration: const Duration(seconds: 3),
          ));
        }
      case AvaTourEnd.skipped:
      case AvaTourEnd.closed:
        break;
    }
  }

  /// Тур амали ёки якундаги танлов — МАВЖУД экранлар ва дарвозалар (＋ менюси ва бош экран билан бир хил йўллар).
  Future<void> _runTourTarget(AvaTourCtaTarget target, {AvaTourSheetItem? item}) async {
    final phone = canonicalPhoneId(context.read<HomeController>().phone);
    final hasPhone = phoneDigits(phone).length >= 9;
    switch (target) {
      case AvaTourCtaTarget.supermarket:
        await _openHomeMarket(kHomeMarketEntries.firstWhere((e) => e.id == 'supermarket'));
      case AvaTourCtaTarget.marketProduct:
        if (!hasPhone) { needPhoneForAction(context); return; }
        // Аралаш «＋» билан бир хил (`cheap_products_screen.dart`): шаклда Аралаш танланган, бошқа очиқ бозорлар чипда.
        if (!HomeModuleGate.canOpen('cheap_products_home')) {
          HomeModuleGate.onTapBlocked(context, 'cheap_products_home');
          return;
        }
        await openNewProduct(context, push: _push);
        AralashFeedCache.invalidate(AralashFeedCache.shop);
        if (mounted) unawaited(_refreshShopPresence());
      case AvaTourCtaTarget.skillsSheet:
      case AvaTourCtaTarget.transportSheet:
        if (item != null) await _runTourSheetItem(item);
      case AvaTourCtaTarget.myShop:
        if (!hasPhone) { needPhoneForAction(context); return; }
        // ＋ → «Онлайн дўкон» билан бир хил: дўкони бор — доим; йўқ — `cheap_products_home` дарвозаси.
        if (!_shop.any && !HomeModuleGate.canOpen('cheap_products_home')) {
          HomeModuleGate.onTapBlocked(context, 'cheap_products_home');
          return;
        }
        await openMyShop(context, phone: phone, presence: _shop, push: _push);
        if (mounted) unawaited(_refreshShopPresence());
      case AvaTourCtaTarget.adCenter:
        await _push(const AdCenterScreen());
      case AvaTourCtaTarget.robotSheet:
        // Робот тугмалари варағи (6 тугма, чат йўқ) — пуфакча босилгандаги ўша варақ.
        await openAvaBubbleAssistant(Navigator.of(context), module: AvaBubbleModules.home);
    }
  }

  /// Варақ банди — ＋ менюсидаги амал ([_runCreateAction]: дарвоза, телефон, «Тез кунда») ёки бош экран карточкаси.
  Future<void> _runTourSheetItem(AvaTourSheetItem item) async {
    final hasPhone = phoneDigits(context.read<HomeController>().phone).length >= 9;
    final gates = _createGates();
    Future<void> create(AvaCreateAction a) async => await _runCreateAction(a, gates, hasPhone: hasPhone);
    void tile(String id) => _catalogById()[id]?.onTap();
    debugPrint('[Home] tour sheet item=${item.name}');
    switch (item) {
      case AvaTourSheetItem.service:
        await create(AvaCreateAction.service);
      case AvaTourSheetItem.vacancies:
        await _openGated('jobs', const VacanciesScreen());
      case AvaTourSheetItem.hire:
        if (!hasPhone) { needPhoneForAction(context); return; }
        await _openGated('jobs', const VacancyFormScreen());
      case AvaTourSheetItem.tutor:
        await create(AvaCreateAction.tutor);
      case AvaTourSheetItem.homeCook:
        await create(AvaCreateAction.homeCook);
      case AvaTourSheetItem.taxi:
        tile('local_taxi');
      case AvaTourSheetItem.intercity:
        tile('intercity');
      case AvaTourSheetItem.marshrut:
        tile('marshrut');
      case AvaTourSheetItem.driver:
        await create(AvaCreateAction.driver);
      case AvaTourSheetItem.cargo:
        tile('yuk_local');
      case AvaTourSheetItem.courier:
        await create(AvaCreateAction.courier);
    }
  }

  /// Бош саҳифа ҳозир «бўш»ми: устида ойна/варақ/саҳифа йўқ, «Бош» таби, splash ёпиқ (splash пайтида илова
  /// [TickerMode] ўчиқ), илова олдинги планда.
  bool _homeIdleNow() {
    if (!mounted || _tab != AvaNavTab.home) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return false;
    if (!TickerMode.getValuesNotifier(context).value.enabled) return false;
    final ls = WidgetsBinding.instance.lifecycleState;
    return ls == null || ls == AppLifecycleState.resumed;
  }

  /// Бош саҳифа кетма-кет икки текширувда бўш бўлгунча кутади (ойна ёпилиб, кейингиси очилаётган пайт ўтказилади).
  Future<void> _waitHomeIdle() async {
    var calm = 0;
    while (mounted && calm < 2) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      calm = _homeIdleNow() ? calm + 1 : 0;
    }
  }

  /// Рўйхатдан ўтган телефон (рақамлар); меҳмон — бўш. [HomeController] кечроқ юкланса ҳам — қурилмадан.
  Future<String> _registeredUid() async {
    final fromCtrl = phoneDigits(context.read<HomeController>().phone);
    if (fromCtrl.length >= 9) return fromCtrl;
    try {
      return phoneDigits((await SharedPreferences.getInstance()).getString('user_phone') ?? '');
    } catch (_) {
      return '';
    }
  }

  /// Home яна кўринганда.
  /// [revealWallet]: фақат профил/ҳамён дан қайтганда — хизматдан
  /// қайтганда ҳамён мажбурий очилмайди (сатҳ силжиши йўқ).
  void _onHomeResurface({bool revealWallet = false}) {
    if (!mounted) return;
    if (revealWallet) setState(() => _walletReveal++);
    // Config sync — fade тугагач, фақат керак бўлса; ортиқча rebuild йўқ.
    _scheduleDeferredConfigBootstrap();
    unawaited(_checkLocationSuggestion());
    // Аудит H6 (2026-12-07): ҳар «орқага»да эмас — охирги ўқишдан [_createStateTtl] ўтган бўлса. Ролни ўзгартира
    // оладиган оқимлардан (иш панели, курьер, ҳайдовчи тури) қайтганда ўша оқимлар ўзи дарҳол янгилайди.
    if (_stale(_rolesAt)) unawaited(_refreshDriverRoles());
    unawaited(_syncUnread());
  }

  /// Бўлим калити: тортиб янгилашда ўзгаради → бўлим қайта яратилади.
  Key _sectionKey(String base) => ValueKey('${base}_$_refreshEpoch');

  /// Провайдер бўлмаса (тест) — ўзи яратади (Firebase лазй), `MessagesTab` билан бир хил.
  DealChatRepository _dealRepo() {
    try {
      return context.read<DealChatRepository>();
    } on ProviderNotFoundException {
      return DealChatRepository();
    }
  }

  /// Хабарлар белгисини ҳозирги телефон/аудиторияга мослайди.
  Future<void> _syncUnread() =>
      _unread.sync(context.read<HomeController>().phone);

  /// Тортиб янгилаш: конфиг, ҳудуд таклифи, ҳайдовчи ҳолати, белги қайта
  /// ўқилади ва ҳар бўлим қайта яратилиб ўз маълумотини қайта сўрайди.
  ///
  /// Индикатор камида ярим сония кўринади — бўлимлар ўзи мустақил юклангани
  /// учун ҳисоб-китоб кутилмайди, лекин «ҳеч нарса бўлмади» таассуроти
  /// қолмасин.
  Future<void> _refreshHome() async {
    if (!mounted) return;
    final home = context.read<HomeController>();
    setState(() => _refreshEpoch++);
    // Тасмалар бўлишадиган уй-жой сўрови (эга 2026-12-19) — тортиб янгилашда кешдан эмас.
    HomeRealtyFeed.invalidate();
    _restaurantsTester = null;
    _lastLocationCheckAt = null;
    _lastDeferredBootstrapAt = null;
    await Future.wait<void>([
      ServiceConfigHolder.bootstrap(),
      home.refreshUser(),
      _checkLocationSuggestion(),
      _refreshDriverRoles(),
      _refreshShopPresence(),
      _resolveAiChatGate(force: true),
      _syncUnread(),
      _resolveRestaurantsCard(),
      _adFeed.refresh(),
      _refreshTickerPaid(),
      _resolveInsuranceCard(refresh: true),
      _resolveHolidayCards(),
      Future<void>.delayed(const Duration(milliseconds: 500)),
    ].map((f) => f.catchError((Object _) {})));
  }

  /// Pop анимациясидан кейин silent bootstrap; 45 с ичида такрорланмайди.
  void _scheduleDeferredConfigBootstrap() {
    final now = DateTime.now();
    if (_lastDeferredBootstrapAt != null &&
        now.difference(_lastDeferredBootstrapAt!) <
            const Duration(seconds: 45)) {
      return;
    }
    _deferredBootstrapTimer?.cancel();
    _deferredBootstrapTimer = Timer(const Duration(milliseconds: 320), () {
      if (!mounted) return;
      _lastDeferredBootstrapAt = DateTime.now();
      unawaited(ServiceConfigHolder.bootstrap());
    });
  }

  /// Single `users/{uid}` stream (WalletCard) also drives geo config — no
  /// second Firestore watch.
  void _maybeApplyUserGeo(UserModel? user) {
    if (user == null) return;
    final areaId = user.serviceAreaId.trim();
    final districtId = user.districtId.trim();
    if (areaId.isEmpty && districtId.isEmpty) return;
    if (areaId == _lastAppliedServiceAreaId &&
        districtId == ServiceConfigHolder.districtId) {
      return;
    }
    _lastAppliedServiceAreaId = areaId;
    unawaited(() async {
      if (user.regionId.isNotEmpty && districtId.isNotEmpty) {
        await ServiceConfigHolder.applyGeo(
          regionId: user.regionId,
          districtId: districtId,
          serviceAreaId: areaId,
        );
      } else if (areaId.isNotEmpty) {
        await ServiceConfigHolder.applyServiceArea(areaId);
      }
      if (mounted) setState(() {});
    }());
  }


  /// Локациядан аниқланган туман (1б, D-GEO-12/13) — ҳудуд ойнасида
  /// «Ҳозирги жойим» пункти; `null` — аниқланмаган.
  GeoArea? _locationArea;

  DateTime? _lastLocationCheckAt;

  /// GPS туманини аниқлаш ва тепага қўйиш (эга, 2026-11-01: биринчи ўрин GPS, иккинчи — қўлда
  /// танлов, у телефон бошқа туманга кўчгунча сақланади — [GeoContext.applyGps]). Рухсат бу ерда
  /// СЎРАЛМАЙДИ ([_askLocationOnce] бир марта сўрайди); 10 дақиқада бир марта ([force] — дарҳол).
  /// Аввалги «Сиз ҳозир …дасиз» баннери (D-GEO-12) ўрнига — тасдиқсиз, ўзи.
  Future<void> _checkLocationSuggestion({bool force = false}) async {
    final now = DateTime.now();
    if (!force &&
        _lastLocationCheckAt != null &&
        now.difference(_lastLocationCheckAt!) < const Duration(minutes: 10)) {
      return;
    }
    _lastLocationCheckAt = now;
    final area = await LocationAreaService().detect();
    if (!mounted) return;
    setState(() => _locationArea = area);
    await GeoContext.applyGps(area);
  }

  /// Биринчи очилишда жойлашув рухсати (ихчам ойна, бир марта). Берилса — GPS дарҳол.
  Future<void> _askLocationOnce() async {
    final granted = await askLocationPermissionOnce(context);
    if (granted && mounted) await _checkLocationSuggestion(force: true);
  }

  @override
  void dispose() {
    _adFeed.dispose();
    _tickerPaid.dispose();
    AvaTourHub.requests.removeListener(_onTourRequested);
    if (AvaTourHub.afterFinish == _afterTourFinish) AvaTourHub.afterFinish = null;
    if (AvaDigestHub.homeRunner == _runDigestAction) {
      AvaDigestHub.homeRunner = null;
      AvaDigestHub.viewer = null;
      AvaDigestHub.available = null;
    }
    _searchResultsOpen.removeListener(_syncCrowdPaused);
    _tourActive.removeListener(_syncCrowdPaused);
    _searchResultsOpen.dispose();
    _tourActive.dispose();
    _crowdPaused.dispose();
    _tourWalletHold.dispose();
    _tourAdHold.dispose();
    _searchFocus.dispose();
    _homeLive.removeListener(_onHomeLiveChanged);
    _homeLive.dispose();
    _appLive.dispose();
    _lazyRecheck.dispose();
    _deferredBootstrapTimer?.cancel();
    _promoSub?.cancel();
    _unread.dispose();
    _homeScroll.dispose();
    if (_configListener != null) {
      ServiceConfigHolder.revision.removeListener(_configListener!);
      GeoContext.revision.removeListener(_configListener!);
    }
    PendingShopLink.arrivals.removeListener(_onShopLinkArrived);
    PendingTreeInvite.arrivals.removeListener(_onTreeInviteArrived);
    InviteLinkCache.current.removeListener(_onInviteLinkChanged);
    PendingInviteCode.arrivals.removeListener(_onInviteCodeArrived);
    _homeCtrl?.removeListener(_onHomeControllerChanged);
    super.dispose();
  }

  void _onShopLinkArrived() {
    if (mounted) unawaited(PendingShopLink.openIfAny(context));
  }

  void _onTreeInviteArrived() {
    if (mounted) unawaited(PendingTreeInvite.openIfAny(context));
  }

  void _showAgroPromo(void _) {
    if (!mounted) return;
    final loc = AppLocalizations.of(context)!;
    final c = context.read<HomeController>();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.tr('agro_news_title')),
        content: Text(
          loc.translate(c.agroPromoBodyKey) +
              (c.agroPromoExtraKey.isNotEmpty
                  ? '\n\n${loc.translate(c.agroPromoExtraKey)}'
                  : ''),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(context.tr('understand')),
          ),
        ],
      ),
    );
  }

  Future<void> _push(Widget screen) async {
    if (!mounted) return;
    await Navigator.push(
      context,
      PageRouteBuilder(
        pageBuilder: (_, a, __) => screen,
        transitionsBuilder: (_, a, __, child) =>
            FadeTransition(opacity: a, child: child),
        transitionDuration: const Duration(milliseconds: 280),
      ),
    );
    // Home яна кўринганда spotlight авто қайта.
    if (mounted) _onHomeResurface();
  }

  /// Бўлимдаги маҳсулотни очиш: тафсилот остида ТЕГИШЛИ БОЗОР экрани
  /// туради (Аҳоли / Улгуржи / Хитой бозори) — қаранг: [pushDetailOverMarket].
  Future<void> _pushOverMarket(
    Widget market,
    Future<void> Function() openDetail,
  ) async {
    if (!mounted) return;
    await pushDetailOverMarket(context, market: market, openDetail: openDetail);
    if (mounted) _onHomeResurface();
  }

  static const _paymentOpenFailedKeys = {
    'pay_click': 'click_open_failed',
    'pay_payme': 'payme_open_failed',
    'pay_paynet': 'paynet_open_failed',
  };

  Future<void> _openPaymentProvider(PaymentProviderApp app) async {
    final opened = await openPaymentProviderApp(app);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr(_paymentOpenFailedKeys[app.id]!)),
        ),
      );
    }
  }

  /// Танишув — ТАШҚИ Telegram бот (@bilish_tanish_bot).
  ///
  /// Эга қарори (2026-09-26, аввалги талабга қайтиш): бўлим фойдаланувчини
  /// тўғридан-тўғри ботга олиб боради. Сабаби ўлчовдан аниқ: ботда 18 744
  /// ойлик фойдаланувчи бор, иловадаги `dating_profiles` коллекцияси эса
  /// БЎШ (0 профил) — яъни илова ичидаги экран фойдаланувчини бўш рўйхатга
  /// олиб борарди.
  ///
  /// [DatingHomeScreen] ва унинг CF'лари РЕПОДА ҚОЛАДИ (ўчирилмайди) —
  /// келажакда бот билан синхронлаш қилинса, улар тайёр туради. Ҳозир
  /// уларга ҳеч қаердан йўл йўқ.
  ///
  /// Эга 2026-11-29: ҲАР кириш жойи (бош карточка, «Барча хизматлар», қидирув/модул) шу ердан ўтади —
  /// ёш 18..50 бўлмаса бот очилмайди ([datingViewerAccess]). Сана йўқ — «18+, санангизни киритинг»
  /// ойнаси («Киритиш» → профил); ёш ташқарида — жим (ёш ошкор этилмайди); меҳмон — аввал телефон.
  Future<void> _openDating() async {
    if (!ServiceConfigHolder.isOpenable('dating')) {
      _showTezKundaSnack();
      return;
    }
    final phone = phoneDigits(context.read<HomeController>().phone);
    if (phone.length < 9) {
      needPhoneForAction(context);
      return;
    }
    var birthDate = _user?.birthDate;
    if (_user == null) {
      // Оқим ҳали келмаган — бир марта ўқиймиз (бўш деб ноўрин изоҳ чиқмасин).
      try {
        birthDate = (await context.read<UserRepository>().getById(phone))?.birthDate;
      } catch (e) {
        debugPrint('[Home] DATING_USER_READ_FAILED: $e');
      }
    }
    if (!mounted) return;
    switch (datingViewerAccess(birthDate)) {
      case DatingViewerAccess.needsBirthDate:
        await showBirthDateRequiredDialog(context, messageKey: 'dating_birth_hint');
        return;
      case DatingViewerAccess.hidden:
        return;
      case DatingViewerAccess.allowed:
        break;
    }
    if (!mounted) return;
    await openDatingTelegramBot(context);
  }

  /// «Кафе-Ресторан» (D-REST-6): модул «Тез кунда» бўлса ҳам INTERNAL
  /// синовчи киради (сервер `testerIds`, logistics намунаси, 42-банд).
  Future<void> _openRestaurants({double? lat, double? lng}) async {
    final openable = HomeModuleGate.canOpen('restaurants');
    if (!openable && !await RestaurantsRepository().hasAccess()) {
      if (mounted) HomeModuleGate.onTapBlocked(context, 'restaurants');
      return;
    }
    if (!mounted) return;
    await _push(RestaurantsListScreen(userLat: lat, userLng: lng));
  }

  Future<void> _openModule(HomeModule m) async {
    if (m.id == 'restaurants') {
      await _openRestaurants();
      return;
    }
    if (!HomeModuleGate.canOpen(m.id)) {
      HomeModuleGate.onTapBlocked(context, m.id);
      return;
    }
    final Widget screen;
    switch (m.id) {
      case 'bread':
        screen = const BreadScreen();
        break;
      case 'cheap_products_home':
        screen = const CheapProductsScreen();
        break;
      case 'marshrut':
        screen = const MarshrutTaxiScreen();
        break;
      case 'local_taxi':
        screen = const LocalTaxiScreen();
        break;
      case 'intercity':
        screen = const IntercityTaxiScreen();
        break;
      case 'jobs':
        screen = const JobsScreen();
        break;
      case 'tv_market':
        screen = const TvMarketFeedScreen();
        break;
      default:
        return;
    }
    await _push(screen);
  }

  /// Фойдаланувчи исми ([homeViewerName]). Ҳамён карточкаси, одамчалар чақириши (эга 2026-12-06) ва тур саломи учун
  /// ягона манба.
  String _viewerName(UserModel? user, HomeController home) => homeViewerName(user?.name, home.name);

  /// Жинс: `users/{phone}.gender` ([UserModel.gender]), бўш бўлса — `user_gender` ([HomeController.gender]);
  /// қийматлар 'male' / 'female' (онбординг шуларни талаб қилади).
  String _viewerGender(UserModel? user, HomeController home) =>
      (user?.gender.trim().isNotEmpty == true ? user!.gender : home.gender)
          .trim()
          .toLowerCase();

  String _displayName(
      BuildContext context, UserModel? user, HomeController home) {
    final name = _viewerName(user, home);
    final phone =
        user?.phone.trim().isNotEmpty == true ? user!.phone : home.phone;
    if (name.isEmpty) {
      return phone.isNotEmpty ? phone : context.tr('user_default_name');
    }
    final gender = _viewerGender(user, home);
    final key = gender == 'female'
        ? 'home_display_name_opa'
        : 'home_display_name_aka';
    return context.tr(key).replaceAll('{name}', name);
  }

  void _showTezKundaSnack() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(context.tr('home_coming_soon')),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// Yuk modullari (`yuk_local` / `yuk_intercity`): region gate + telefon
  /// majburiy (e'lon egaligi telefon bo'yicha).
  Future<void> _openYukModule(String moduleId, Widget screen) async {
    if (!ServiceConfigHolder.isOpenable(moduleId)) {
      _showTezKundaSnack();
      return;
    }
    final phone = phoneDigits(context.read<HomeController>().phone);
    if (phone.length < 9) {
      needPhoneForAction(context);
      return;
    }
    await _push(screen);
  }

  /// Охирги ўқилган фойдаланувчи ҳужжати (манзил координатаси — сўров
  /// формасининг бошланғич жойлашуви учун). `build`даги оқимдан ёзилади.
  UserModel? _user;

  // Аудит H3 (2026-12-07): `users/{uid}` ва тепа банер матнлари оқими `build`да ЯРАТИЛМАЙДИ. Аввал бош саҳифанинг
  // ҳар қайта қурилишида (конфиг, роль, белги, ҳудуд…) янги оқим берилар, StreamBuilder эски Firestore
  // тингловчисини ёпиб янгисини очарди. Энди — фақат телефон (ёки тикер аудиторияси) ўзгарганда.
  Stream<UserModel?>? _userStream;
  String _userStreamUid = '';

  Stream<UserModel?> _userStreamFor(UserRepository repo, String uid) {
    if (_userStream == null || _userStreamUid != uid) {
      _userStreamUid = uid;
      // Эга 2026-12-19: тингловчи «Бош» кўринмаганда ёпилади ([_homeLive]); охирги ҳолат (ҳамён, исм) қолади.
      _userStream = uid.length >= 9 ? homeLiveStream(() => repo.watch(uid), _homeLive) : Stream<UserModel?>.value(null);
    }
    return _userStream!;
  }

  Stream<List<HomeTickerAd>>? _tickerStream;
  String _tickerStreamKey = '';

  /// Аудитория (`UserAudience`: ҳайдовчи ҳуқуқи) ўзгарса ёки тортиб янгиланса — қайта уланади (аввалгидек).
  Stream<List<HomeTickerAd>> _tickerStreamFor(HomeTickerRepository repo) {
    final key = '${_driverRoles.isDriver}|$_refreshEpoch';
    if (_tickerStream == null || _tickerStreamKey != key) {
      _tickerStreamKey = key;
      // Эга 2026-12-19: «Бош» кўринмаганда тингловчи ёпилади ([_homeLive]); карусел охирги матнларни кўрсатиб туради.
      _tickerStream = homeLiveStream(() => repo.watchForModuleCurrentRole('home_search'), _homeLive);
    }
    return _tickerStream!;
  }

  /// Қидирувдаги intent карточкаси босилганда (аудит №4).
  ///
  /// Фақат `demand_intent` дарвозаси очиқ бўлганда чақирилади (қаранг:
  /// `HomeGlobalSearchBar(onIntent: …)`). «Уста чақириш» — сўров формаси;
  /// ядрога уланмаган йўналишлар — иловада аллақачон ишлайдиган экран.
  Future<void> _openIntent(IntentResult intent) async {
    switch (intentTargetFor(intent)) {
      case IntentTarget.composer:
        await _openDemandComposer(intent);
      case IntentTarget.courier:
        if (!ServiceConfigHolder.isOpenable('courier')) {
          _showTezKundaSnack();
          return;
        }
        if (phoneDigits(context.read<HomeController>().phone).length < 9) {
          needPhoneForAction(context);
          return;
        }
        await _push(
          CourierServicesHubScreen(
            items: courierConnectedServices(context, a: _serviceActions),
          ),
        );
      case IntentTarget.intercityTaxi:
        await _openModule(HomeModulesCatalog.byId('intercity'));
      case IntentTarget.realty:
        if (!ServiceConfigHolder.isOpenable('realty')) {
          _showTezKundaSnack();
          return;
        }
        await _push(const RealtyScreen());
      case IntentTarget.market:
        await _openModule(HomeModulesCatalog.byId('cheap_products_home'));
      case IntentTarget.freightLocal:
        await _openYukModule('yuk_local', const YukLocalScreen());
      case IntentTarget.none:
        break;
    }
  }

  /// «Уста чақириш» сўров формаси. Телефон ва манзил координатаси шарт:
  /// форма жойлашув танлагични кўрсатмайди, координатасиз юбориб бўлмайди.
  Future<void> _openDemandComposer(IntentResult intent) async {
    final phone = phoneDigits(context.read<HomeController>().phone);
    if (phone.length < 9) {
      needPhoneForAction(context);
      return;
    }
    final adapter = kDemandUiAdapters[intent.module];
    if (adapter == null) return;
    final point = demandPointFromAddress(_user?.address);
    if (point == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('intent_need_address'))),
      );
      _selectTab(AvaNavTab.cabinet);
      return;
    }
    await _push(DemandComposerScreen(
      adapter: adapter,
      repository: DemandRepository(),
      intent: intent,
      initialLocation: point,
    ));
  }

  Future<void> _openSearchEntry(SearchIndexEntry e) async {
    final module = e.moduleId.trim();
    if (module.isEmpty) return;

    if (e.type == SearchIndexEntry.typeIntercityRoute) {
      await _push(
        IntercityTaxiScreen(
          autoFrom: e.from.isNotEmpty ? e.from : null,
          autoTo: e.to.isNotEmpty ? e.to : null,
        ),
      );
      return;
    }

    // Онлайн дўкон (2026-10-25): дўкон/йўналиш натижаси — айнан шу дўкон (йўналиш танланган); маҳсулот — ўзининг
    // экрани (ҳолати қайта текширилади, дўкон тугмаси ўз йўналишини очади). Топилмаса — Аҳоли бозори.
    if (e.type == SearchIndexEntry.typeShop && (e.targetOwnerUid.isNotEmpty || e.targetOwner.isNotEmpty)) {
      // Завод — ўз саҳифаси (эга 2026-11-29); қолгани (ёки ўқилмаса) — онлайн дўкон. Махфийлик 2-қисм (эга
      // 2026-12-15): эга uid бўйича; uid'и ҳали йўқ эски индекс ёзуви — телефон бўйича (ўтиш даври).
      await _push(await resolveBusinessPage(
          ownerUid: e.targetOwnerUid,
          ownerPhone: e.targetOwnerUid.isEmpty ? e.targetOwner : '',
          businessId: e.targetBusinessId,
          source: 'search'));
      return;
    }
    if (e.type == SearchIndexEntry.typeRestaurant && e.sourceId.isNotEmpty) {
      await openRestaurantChecked(context, e.sourceId, source: 'search', push: _push);
      return;
    }
    if (e.type == SearchIndexEntry.typeShopItem && e.sourceId.isNotEmpty) {
      final item = await TvShopRepository()
          .fetchItem(e.sourceId)
          .catchError((Object _) => null);
      if (!mounted) return;
      if (item != null) {
        await _push(TvShopItemDetailScreen(item: item, showShopButton: true, source: 'search'));
        return;
      }
    }

    // AVA товари / эски «AVA дўкони» хизмат картаси — алоҳида дўкон экрани
    // йўқ (2026-10-07): товар — ўзининг тафсилоти, хизмат — Улгуржи бозор.
    // `wholesale_market` — қидирув индексидаги янги хизмат картаси.
    if (e.type == SearchIndexEntry.typePlatformProduct) {
      final p = e.sourceId.isEmpty
          ? null
          : await PlatformProductsRepository()
              .getById(e.sourceId)
              .catchError((Object _) => null);
      if (!mounted) return;
      if (p != null && p.active) {
        await _openPlatformProduct(p, const []);
      } else {
        await _openWholesale(WholesaleProduct.marketWholesale);
      }
      return;
    }
    if (module == 'platform' || module == 'wholesale_market') {
      await _openWholesale(WholesaleProduct.marketWholesale);
      return;
    }

    if (e.type == SearchIndexEntry.typeBreadProduct ||
        (module == 'bread' && e.sourceId.isNotEmpty && e.type != SearchIndexEntry.typeService)) {
      await _push(
        BreadScreen(
          highlightProductId:
              e.type == SearchIndexEntry.typeBreadProduct ? e.sourceId : null,
        ),
      );
      return;
    }

    // «Овқат» модули олиб ташланди (2026-10-11), ўрнига кафе-ресторанлар.
    // Эски `search_index` food ёзувлари прод'дан ўчирилгунча ресторанларга
    // олиб борамиз — қидирув натижаси «ўлик» бўлиб қолмасин.
    if (e.type == SearchIndexEntry.typeFoodProduct || module == 'food') {
      await _openRestaurants();
      return;
    }

    if (e.type == SearchIndexEntry.typeLocalPlace) {
      await _openModule(HomeModulesCatalog.byId('local_taxi'));
      return;
    }

    // Yuk e'loni (har qanday moduleId — eski `yuk_birja` indeks yozuvlari ham)
    // doim shaharlararo doska.
    if (e.type == SearchIndexEntry.typeYukListing ||
        module == 'yuk_intercity') {
      if (!ServiceConfigHolder.isOpenable('yuk_intercity')) {
        _showTezKundaSnack();
        return;
      }
      await _push(
        YukIntercityScreen(
          highlightListingId:
              e.type == SearchIndexEntry.typeYukListing ? e.sourceId : null,
          autoFrom: e.from.isNotEmpty ? e.from : null,
          autoTo: e.to.isNotEmpty ? e.to : null,
        ),
      );
      return;
    }

    switch (module) {
      case 'yuk_local':
      // Eski indeksdagi `yuk_birja` xizmat kartasi — avvalgi default scope (local).
      case 'yuk_birja':
        if (!ServiceConfigHolder.isOpenable('yuk_local')) {
          _showTezKundaSnack();
          return;
        }
        await _push(const YukLocalScreen());
        return;
      case 'milk':
        await _push(const MilkPickupScreen());
        return;
      case 'oil_change':
        await _push(const OilChangeHomeScreen());
        return;
      case 'carpet_wash':
        await _push(const CarpetWashScreen());
        return;
      case 'circles':
        await _push(const RelativesScreen());
        return;
      case 'courier':
        if (!ServiceConfigHolder.isOpenable('courier')) {
          _showTezKundaSnack();
          return;
        }
        await _push(
          CourierServicesHubScreen(
            items: courierConnectedServices(context, a: _serviceActions),
          ),
        );
        return;
      case 'dating':
        await _openDating();
        return;
      case 'jobs':
        // Бошқа модуллар каби дарвоза (аудит A-3: қидирувдан ёпиқ модул ҳам очиларди).
        if (!ServiceConfigHolder.isOpenable('jobs')) {
          HomeModuleGate.onTapBlocked(context, 'jobs');
          return;
        }
        await _push(
          JobsScreen(
            kind: e.type == SearchIndexEntry.typeService
                ? AdKind.service
                : AdKind.ad,
          ),
        );
        return;
      // «СОТИНГ» модули олиб ташланди — унинг мазмуни («Янги эълон»,
      // «Менинг эълонларим», лента) Бозор модулида тўлиқ бор. Эски
      // `search_index/sell` ёзуви прод'дан ўчирилгунча Бозорга олиб
      // борамиз — қидирув натижаси «ўлик» бўлиб қолмасин.
      case 'sell':
        await _openModule(HomeModulesCatalog.byId('cheap_products_home'));
        return;
      default:
        try {
          final m = HomeModulesCatalog.byId(module);
          await _openModule(m);
        } catch (_) {
          _showTezKundaSnack();
        }
    }
  }

  /// Пастки менюнинг табларини қайта ишлаш.
  Future<void> _onNavTap(AvaNavTab tab) async {
    if (tab == AvaNavTab.create) {
      await _openCreateSheet();
      return;
    }
    _selectTab(tab);
  }

  /// Танланган таб (аудит №13: ҳақиқий таб навигация). «Бош» ҳамиша тирик,
  /// қолган таблар унинг ўрнида кўрсатилади — қаранг: [AvaTabShell].
  AvaNavTab _tab = AvaNavTab.home;

  /// «Бош» скролли: «Бош» табини қайта босиш — тепага.
  final ScrollController _homeScroll = ScrollController();

  /// Қидирув майдончаси — Супермаркет устидаги одамчалар гаплари шу остигача кўтарилади (эга 2026-12-04).
  final GlobalKey _searchCeilingKey = GlobalKey(debugLabel: 'home_search_ceiling');

  /// Робот патрули (эга 2026-12-18) йўлининг тепаси: қидирув майдончасининг пастки чети (экранда) — бет тепада
  /// турганда (айлантирилган бўлса ҳам йўл ўша жойда, сакрамайди). Ўлчаб бўлмаса — `null`.
  double? _robotPatrolTop() {
    final box = _searchCeilingKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final scrolled = _homeScroll.hasClients ? _homeScroll.offset : 0.0;
    return box.localToGlobal(Offset(0, box.size.height)).dy + scrolled;
  }

  /// Қидирув натижалари очиқ — одамчалар анимацияси тўхтайди (гаплар натижалар устидан ўтмасин; тезлик аудити
  /// 2026-12-14 P2 UX, эга 2026-12-15).
  final _searchResultsOpen = ValueNotifier<bool>(false);

  void _selectTab(AvaNavTab tab) {
    if (tab == AvaNavTab.create) return;
    if (tab == _tab) {
      if (tab == AvaNavTab.home &&
          _homeScroll.hasClients &&
          _homeScroll.offset > 0) {
        unawaited(_homeScroll.animateTo(
          0,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOut,
        ));
      }
      return;
    }
    final leaving = _tab;
    setState(() => _tab = tab);
    if (tab == AvaNavTab.home) {
      // Кабинетда исм/расм ўзгарган бўлиши мумкин.
      if (leaving == AvaNavTab.cabinet) {
        unawaited(context.read<HomeController>().refreshUser());
      }
      _onHomeResurface(revealWallet: leaving == AvaNavTab.cabinet);
    }
  }

  /// «Бош»дан бошқа таб мазмуни. Биринчи танланганда яратилади ва яширилганда тирик қолади ([AvaTabShell],
  /// аудит H9 2026-12-07); видео яширин табда ўйнамайди.
  Widget _buildTab(BuildContext context, AvaNavTab tab) => switch (tab) {
        AvaNavTab.avagram => const TvMarketFeedScreen(),
        AvaNavTab.messages => const NewsHubScreen(),
        AvaNavTab.cabinet => const ProfileScreen(),
        _ => const SizedBox.shrink(),
      };

  /// «Буюртмалар» энди алоҳида таб эмас — Кабинет (профил) ичида.
  void _openProfileTab() => _selectTab(AvaNavTab.cabinet);

  /// «＋» менюси учун ҳайдовчи ҳолати (кэш): индикатор ва «Ҳайдовчи панели».
  DriverRoles _driverRoles = DriverRoles.none;
  bool _driverRolesLoaded = false;
  bool _driverRolesLoading = false;

  /// Бир вақтда фақат битта ўқиш (single-flight): build, resume ва «＋» бир пайтда
  /// чақирса ҳам Firestore'га битта сўров кетади (аудит К-5, кенгаш P3).
  Future<void>? _rolesInFlight;
  DateTime? _rolesAt;

  Future<void> _refreshDriverRoles() =>
      _rolesInFlight ??= _loadDriverRoles().whenComplete(() {
        _rolesInFlight = null;
        _rolesAt = DateTime.now();
      });

  Future<void> _loadDriverRoles() async {
    final uid = phoneDigits(context.read<HomeController>().phone);
    if (uid.length < 9) return;
    final roles = await context.read<DriverRepository>().driverRoles(uid);
    // Аудитория белгиси (янгиликлар, тасма, push) — ҳуқуқдан; фақат ҳолат
    // ҳақиқатан ўқилганда (узилишда "ҳайдовчи эмас" деб ёзиб юбормаймиз).
    // `await`: аудитория белгиси ёзилиб бўлгач Хабарлар белгиси уни ўқийди
    // (ҳайдовчи ҳуқуқи келса аудитория `user` → `driver` бўлади).
    if (roles.known) await UserAudience.saveTaxiDriver(roles.isDriver);
    if (!mounted) return;
    setState(() {
      _driverRoles = roles;
      _driverRolesLoaded = true;
    });
    unawaited(_syncUnread());
  }

  /// «＋» менюсидаги «Онлайн дўкон» қатори учун: эгада маҳсулот борми (кэш).
  /// Ўқилмаса — «йўқ» (қатор аввалги «очиш» оқимига қайтади).
  MyShopPresence _shop = MyShopPresence.none;
  bool _shopLoaded = false;

  Future<void>? _shopInFlight;
  DateTime? _shopAt;

  Future<void> _refreshShopPresence() =>
      _shopInFlight ??= _loadShopPresence().whenComplete(() {
        _shopInFlight = null;
        _shopAt = DateTime.now();
      });

  /// «＋» очилганда ҳолат шундан эски бўлса қайта ўқилади. Иш/дўкон оқимидан
  /// қайтганда эса доим янгиланади (воқеага асосланган, кенгаш P3).
  static const _createStateTtl = Duration(seconds: 60);

  bool _stale(DateTime? at) =>
      at == null || DateTime.now().difference(at) > _createStateTtl;

  /// «＋» иккинчи марта босилса — иккинчи варақ очилмайди.
  bool _createSheetBusy = false;

  Future<void> _loadShopPresence() async {
    final phone = canonicalPhoneId(context.read<HomeController>().phone);
    if (phoneDigits(phone).length < 9) return;
    final presence = await MyShopPresence.load(phone);
    if (!mounted) return;
    setState(() {
      _shop = presence;
      _shopLoaded = true;
    });
  }

  /// «＋» — «Менинг бизнесим»: харита · видео · эълон · хизмат · онлайн дўкон ·
  /// ҳайдовчи · курьер · юк ташувчи · уй ошпази · кафе · китоб · AVA AI.
  Future<void> _openCreateSheet() async {
    if (_createSheetBusy) return;
    _createSheetBusy = true;
    try {
      // Бўлимдан орқага қайтилса — «＋» менюси қайта очилади (эга, 2026-11-03: «фақат бир қадам
      // орқага»). Меню ёпилса, бўлим очилмаса ёки бошқа экранга ўтилган бўлса — тўхтайди.
      await runCreateSheetLoop(
        openOnce: _openCreateSheetInner,
        stillHere: () => mounted && (ModalRoute.of(context)?.isCurrent ?? false),
      );
    } finally {
      _createSheetBusy = false;
    }
  }

  /// 	rue — бўлим экрани очилиб, ундан қайтилди (менюни қайта кўрсатиш керак).
  Future<bool> _openCreateSheetInner() async {
    final hasPhone = phoneDigits(context.read<HomeController>().phone).length >= 9;
    // Совуқ ишга туширишда телефон кечроқ тайёр бўлади — ҳолат ҳали юкланмаган
    // бўлса, менюни кўрсатишдан олдин қисқа муддат кутамиз. Телефонсиз — кутиш
    // маъносиз (ўқиш бўлмайди), варақ дарҳол очилади.
    final aiChatLoaded = AssistantChatGate.loadedFor(context.read<HomeController>().phone);
    if (hasPhone && (!_driverRolesLoaded || !_shopLoaded)) {
      await Future.wait<void>([
        if (!_driverRolesLoaded) _refreshDriverRoles(),
        if (!_shopLoaded) _refreshShopPresence(),
        if (!aiChatLoaded) _resolveAiChatGate(),
      ]).timeout(const Duration(milliseconds: 1500),
          onTimeout: () => const <void>[]);
      if (!mounted) return false;
    } else {
      if (_stale(_rolesAt)) unawaited(_refreshDriverRoles());
      if (_stale(_shopAt)) unawaited(_refreshShopPresence());
      if (hasPhone && !aiChatLoaded) unawaited(_resolveAiChatGate());
    }
    // Модул дарвозаси — каталог билан бир манба (эга, 2026-10-30): админда ёпиқ — йўқ;
    // «Тез кунда»/«Ҳамкорлик» — кўринади-ю очилмайди (Q-1); вебда видео — «фақат иловада» (Q-2).
    // «AVA AI» — эркин AI чат сервер калити ўчиқ бўлса йўқ ([AssistantChatGate], эга 2026-12-17).
    final gates = _createGates();
    final action = await showAvaCreateSheet(
      context,
      driverRoles: _driverRoles,
      hasShop: _shop.any,
      hidden: gates.hidden,
      locked: gates.locked,
      needsPhone: !hasPhone,
    );
    if (action == null || !mounted) return false;
    return _runCreateAction(action, gates, hasPhone: hasPhone);
  }

  /// «＋» банди амали — меню ва «Бугун AVA'да» таклифлари учун БИТТА йўл (эга 2026-12-17; дарвоза, телефон,
  /// «фақат иловада» — менюдагидек).
  Future<bool> _runCreateAction(AvaCreateAction action, AvaCreateGates gates, {required bool hasPhone}) async {
    switch (avaCreateRoute(action, gates, hasPhone: hasPhone)) {
      case AvaCreateRoute.appOnly:
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(context.tr('home_create_video_app_only')),
          duration: const Duration(seconds: 3),
        ));
        return false;
      case AvaCreateRoute.soon:
        HomeModuleGate.onTapBlocked(context, gates.blockedModule[action] ?? '');
        return false;
      case AvaCreateRoute.needPhone:
        needPhoneForAction(context);
        return false;
      case AvaCreateRoute.open:
        break;
    }

    // Китоб ва AVA AI телефонсиз ҳам очилади (AI ўзи рўйхатдан ўтишни таклиф қилади).
    if (action == AvaCreateAction.book) {
      await _push(const AvaBookScreen());
      return true;
    }
    if (action == AvaCreateAction.assistant) {
      await openAssistantEntry(
        context,
        phone: context.read<HomeController>().phone,
        push: _push,
      );
      return true;
    }

    // Қолган барча йўллар эгалик телефонига боғланган (телефон юқорида текширилди).
    final phone = canonicalPhoneId(context.read<HomeController>().phone);

    switch (action) {
      case AvaCreateAction.video:
        await _push(const TvPublishScreen());
      case AvaCreateAction.ad:
        await _push(
          const JobsScreen(kind: AdKind.ad, openAddSheet: true),
        );
      case AvaCreateAction.service:
        await _push(
          const JobsScreen(
            kind: AdKind.service,
            openAddSheet: true,
          ),
        );
      case AvaCreateAction.shopOnline:
        // Ягона оқим (`openMyShop`): дўкони бор — «Менинг дўконим», йўқ — биринчи кириш
        // (ном + бозор). AVAGram видеосидаги «Дўкон» тугмаси ҳам шуни чақиради.
        await openMyShop(
          context,
          phone: phone,
          presence: _shop,
          push: _push,
        );
        // Қайтганда ҳолат янгиланади: маҳсулот қўшилган бўлса қатор энди
        // «Менинг дўконим».
        if (mounted) unawaited(_refreshShopPresence());
      case AvaCreateAction.wholesale:
        // Улгуржи/Ишлаб чиқарувчи (эга, 2026-11-13): тасдиқланган сотувчига форма дарҳол.
        await openWholesaleSeller(context, phone: phone);
        if (mounted) {
          _onHomeResurface();
          unawaited(_refreshShopPresence());
        }
      case AvaCreateAction.smPartner:
        // «AVA ҳамкори» (эга 2026-12-03): ҳамкор бўлмаса — рўйхатдан ўтиш, бўлса — кабинет (экран ўзи ҳал қилади).
        await _push(const SmPartnerScreen());
      case AvaCreateAction.businessMap:
        // Эга — HomeController телефони (бошқа оқимлар билан бир хил; аввал экран
        // FirebaseAuth.phoneNumber'ни ўқирди ва у бўш бўлса рўйхат бўш чиқарди — А-7).
        await _push(MyBusinessesScreen(ownerId: phone));
      case AvaCreateAction.driver:
        await _openWork();
      case AvaCreateAction.courier:
        await _openCourierWork();
      case AvaCreateAction.homeCook:
        await openRestaurantBusiness(context, ownerUid: phone, homeCook: true);
      case AvaCreateAction.cafe:
        await openRestaurantBusiness(context, ownerUid: phone, homeCook: false);
      case AvaCreateAction.cargo:
        await _openYukModule('yuk_local', const YukLocalScreen(openPublish: true));
      case AvaCreateAction.tutor:
        // «Ўқув марказлари ва репетиторлар» (эга 2026-11-28): ўқитувчи кабинети.
        await openTutorCabinet(context, phone: phone, onNeedPhone: () => needPhoneForAction(context));
      case AvaCreateAction.book:
      case AvaCreateAction.assistant:
        break; // юқорида ҳал қилинган
    }
    return true;
  }

  /// «＋» → «Ҳайдовчи бўлиш»: «Иш панели» (автомобиль, учта йўналиш, текширув,
  /// ҳамён). Курьер алоҳида банд (эга, 2026-10-16) — бу ерда йўқ. Мантиқ — умумий
  /// [openDriverWork] (батч 153: такси/маршрут экранларидаги қизил «+» ҳам шуни чақиради).
  Future<void> _openWork() => openDriverWork(
        context,
        phone: context.read<HomeController>().phone,
        push: _push,
        openCourierWork: _openCourierWork,
        onRolesChanged: () {
          if (mounted) unawaited(_refreshDriverRoles());
        },
      );

  /// Тур амали («Бугун AVA'да» иш таклифи) — умумий [runDriverWorkChoice] (Иш панели билан бир хил).
  Future<void> _runWorkChoice(WorkChoice picked, DriverRoles roles) => runDriverWorkChoice(
        context,
        picked,
        roles,
        push: _push,
        openCourierWork: _openCourierWork,
        onRolesChanged: () {
          if (mounted) unawaited(_refreshDriverRoles());
        },
      );

  /// Бош саҳифа бўлими тугмаси: модул «Тез кунда»/«Ҳамкорлик» бўлса бўлим кўринади-ю,
  /// очилмайди — сабаби айтилади («＋» билан бир хил қоида, эга 2026-10-30 Q-1).
  Future<void> _openGated(String moduleId, Widget screen) async {
    if (!HomeModuleGate.canOpen(moduleId)) {
      HomeModuleGate.onTapBlocked(context, moduleId);
      return;
    }
    await _push(screen);
  }

  /// «Менинг бизнесларим» бош саҳифа бўлимидан: дарвоза + телефон + эга = HomeController телефони.
  Future<void> _openMyBusinesses() async {
    final phone = canonicalPhoneId(context.read<HomeController>().phone);
    if (phoneDigits(phone).length < 9) {
      needPhoneForAction(context);
      return;
    }
    await _openGated('business_map', MyBusinessesScreen(ownerId: phone));
  }

  /// Курьер: панели бор — панел; ариза кўриб чиқилмоқда — хабар; акс ҳолда
  /// ариза оқими ([runCourierApplyFlow] — ягона жойи шу; профилда энди йўқ).
  /// Қайтганда ҳолат янгиланади: ариза юборилса варақда «кўриб чиқилмоқда» чиқади.
  Future<void> _openCourierWork() async {
    try {
      await _openCourierWorkInner();
    } finally {
      if (mounted) unawaited(_refreshDriverRoles());
    }
  }

  Future<void> _openCourierWorkInner() async {
    var status = _driverRoles.courierStatus;
    if (status.isEmpty) {
      final uid = phoneDigits(context.read<HomeController>().phone);
      try {
        status = await CourierCapabilityRepository().fetchStatus(uid);
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.tr('courier_apply_failed'))),
          );
        }
        return;
      }
      if (!mounted) return;
    }
    if (CourierCapabilityRepository.panelStatuses.contains(status) ||
        CourierCapabilityRepository.finishOnlyStatuses.contains(status)) {
      await _push(const CourierScreen());
      return;
    }
    if (status == CourierCapabilityRepository.applied) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('courier_apply_pending'))),
      );
      return;
    }
    await runCourierApplyFlow(context);
  }
  /// Хизмат каталоги учун амаллар — каталог экранга боғланиб қолмасин.
  HomeServiceActions get _serviceActions => HomeServiceActions(
        push: _push,
        openModule: _openModule,
        openYukModule: _openYukModule,
        openPayment: _openPaymentProvider,
        openDating: _openDating,
        showComingSoon: _showTezKundaSnack,
        datingTileVisible: datingGridTileVisible(_user?.birthDate),
        aiChatTileVisible: AssistantChatGate.open,
      );

  /// Эркин AI чат сервер калити (эга 2026-12-17) — «＋» «AVA AI» ва «chatgpt» плиткаси учун; сеансда бир марта
  /// ([AssistantChatGate]), тортиб янгилашда қайта ([force]). Ҳолат ўзгарса — қайта чизилади.
  bool _aiChatOpen = AssistantChatGate.open;

  Future<void> _resolveAiChatGate({bool force = false}) async {
    final ok = await AssistantChatGate.load(context.read<HomeController>().phone, force: force);
    if (mounted && ok != _aiChatOpen) setState(() => _aiChatOpen = ok);
  }

  /// «Барча хизматлар» — кўринадиган модуллар рўйхати.
  Future<void> _openAllServices() async {
    await _push(
      AllServicesScreen(
        items: allServicesScreenItems(buildHomeServices(context, a: _serviceActions)),
      ),
    );
  }

  // ─── «Енгил дизайн» карточкалари (эга 2026-11-20) ─────────────────────────
  // Тартиб ва дарвоза — `home_lite_cards.dart` (ягона манба, тестланади); очиш —
  // мавжуд йўллар: хизматлар каталоги (`buildHomeServices`) ва ушбу экран helper'лари.

  /// «Кафе-ресторанлар» картаси: модул очиқ — ҳамма; «Тез кунда» — фақат INTERNAL синовчи
  /// ([resolveRestaurantsAccess] — бош саҳифа бўлими ишлатган ўша ягона манба).
  // Модул очиқ бўлса — биринчи кадрдан (кешланган созлама); ёпиқ/синовчи бўлса — сервер текшируви кейин.
  bool _restaurantsAllowed = ServiceConfigHolder.isOpenable(kRestaurantsModuleId);
  bool _restaurantsResolving = false;

  /// Сервер синовчи жавоби — сеансда бир марта (тортиб янгилашда қайта); ҳар конфиг
  /// ўзгаришида callable чақирилмасин (37-банд).
  bool? _restaurantsTester;

  // «Байрам саватчаси» + «Яқинлар туғилган куни» карточкалари (эга 2026-11-26).
  // Охирги маълум саватча ҳолати (телефонда) — карточка дарҳол; сервер жавоби келгач янгиланади (эга 2026-11-30).
  HomeHolidayState _holidayState = (HomeCardHints.basket ?? HomeHolidayState.none).withMarket(holidayMarketCached());
  final _holidayCards = HomeHolidayCards();
  bool _holidayResolving = false;
  bool _birthdayBasket = false;

  // Реклама каруселлари (эга 2026-11-28): учала карусел учун битта юклагич (1 сўров / очилиш ёки тортиб янгилаш).
  final _adFeed = HomeAdCarouselFeed();

  // Тепа банер — пуллик реклама (эга 2026-11-29): бир марта ўқилади (очилиш / тортиб янгилаш), листенер йўқ.
  // Эга 2026-11-30: тепа банер ҳам расмли карусел — пастдаги банерлар шакли (`home_ticker_paid`).
  final _tickerPaid = ValueNotifier<List<HomeBannerPaidAd>>(HomeCardHints.ads(HomeCardHints.adsTicker) ?? const []);

  /// Охирги ўқилган пуллик рўйхат қайси ҳудуд учун (эга 2026-11-29: ҳудуд ўзгарса қайта ўқилади).
  String? _tickerAreaKey;
  static String _activeAreaKey() => '${GeoContext.active.districtId}|${GeoContext.active.regionId}';

  Future<void> _refreshTickerPaid() async {
    final key = _activeAreaKey();
    _tickerAreaKey = key;
    try {
      // Тугаган/ҳали бошланмаганлари ҳам олинади — [_tickerPaidEligible] ҳар алмашишда ўзи ажратади
      // (бугун кечроқ бошланадиган реклама илова ёпилмасдан чиқади).
      final list = await HomeBannerPaidRepository(collection: HomeBannerPaidRepository.tickerCollection)
          .fetchForActiveArea(includeUpcoming: true);
      if (mounted && _tickerAreaKey == key) {
        unawaited(HomeCardHints.saveAds(HomeCardHints.adsTicker, list));
        _tickerPaid.value = list;
      }
    } catch (e) {
      debugPrint('[Home] HOME_TICKER_PAID_LOAD_FAILED: $e');
    }
  }

  /// Тепа банер: пуллик реклама ҳар алмашишда текширилади — вақт ойнаси ва ҲОЗИРГИ фаол ҳудуд (эга 2026-11-29).
  bool _tickerPaidEligible(HomeBannerPaidAd ad, DateTime now) =>
      ad.isEligible(now, GeoContext.active.districtId, GeoContext.active.regionId);

  /// Пуллик Home тарифидаги AVAGram рекламаси айланади; `tv_market` модули кўринмаса — карусел йўқ
  /// (реклама ҳам, «Реклама бериш» ҳам AVAGram'га олиб боради).
  Widget _adCarousel(HomeAdPlacement placement) {
    if (!HomeModuleGate.showInGrid('tv_market')) return const SizedBox.shrink();
    return ValueListenableBuilder<bool>(
      valueListenable: _adFeed.loaded,
      builder: (context, loaded, _) => ValueListenableBuilder<List<HomeBannerPaidAd>>(
      valueListenable: _adFeed.ads,
      builder: (context, ads, _) {
        // Эга 2026-11-29: банерлар каруселларга тақсимланади (бир вақтда такрор йўқ; кам бўлса — қолганида намуна расмлар);
        // 4-карусел ҳам доим (эга 2026-11-29 «ҳа»).
        final list = homeAdDistribution(ads)[placement] ?? const <HomeBannerPaidAd>[];
        return HomeAdCarousel(
          placement: placement,
          // Биринчи юклаш тугагунча скелет (намуна лип этиб алмашмасин).
          loading: !loaded,
          slides: [for (final b in list) HomeAdSlide.fromBanner(b)],
          // Эга 2026-11-29 «б»: банер босилса — рекламачининг AVA ичидаги дўкони/бизнеси, бўлмаса ташқи ҳавола.
          onOpen: (i) => _openHomeBanner(list[i]),
          // «▶ Видео» — AVAGram'да шу банер видеоси.
          onVideo: (i) => _openHomeBannerVideo(list[i]),
          // Эга 2026-11-29: «Реклама бериш» маркази, «Бош экран банери» олдиндан танланган.
          onAdvertise: () => _push(const AdCenterScreen(initial: AdPlacementKind.homeBanner)),
        );
      },
      ),
    );
  }

  Future<void> _openHomeBanner(HomeBannerPaidAd b) async {
    if (b.hasPage) {
      await PendingShopLink.openPublicId(context, b.publicId);
      return;
    }
    if (!b.hasLink) return;
    final uri = Uri.tryParse(b.linkUrl);
    if (uri == null || uri.scheme != 'https') return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('[Home] HOME_BANNER_LINK_FAILED: $e');
    }
  }

  Future<void> _openHomeBannerVideo(HomeBannerPaidAd b) async {
    if (!b.hasVideo) return;
    try {
      final clip = await HomeBannerPaidRepository().fetchVideoClip(b.videoClipId);
      if (!mounted) return;
      if (clip == null) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.tr('home_ad_video_unavailable'))));
        return;
      }
      _push(TvMarketFeedScreen(initialClip: clip));
    } catch (e) {
      debugPrint('[Home] HOME_BANNER_VIDEO_FAILED: $e');
    }
  }

  // Эга 2026-12-06 «модул ёпиқ бўлса кўринмасин»: 2026-11-28 «Админ устун бўлсин» клиент истисноси бекор —
  // Супермаркет ва FOOD City карточкалари модул ёпиқ ҳудудда ҲАММА учун (админ/суперадмин ҳам) кўринмайди ва очилмайди.

  Future<void> _resolveHolidayCards() async {
    if (_holidayResolving || !mounted) return;
    _holidayResolving = true;
    try {
      final s = await _holidayCards.resolve(
        smOpenable: ServiceConfigHolder.isOpenable('supermarket'),
        phone: context.read<HomeController>().phone,
      );
      unawaited(HomeCardHints.saveBasket(s));
      if (mounted && s != _holidayState) setState(() => _holidayState = s);
      // Эга 2026-11-28: карточка сарлавҳаси/расми — ўзи ёки турмуш ўртоғи туғилган кунига 0..kSmBirthdayTitleDays кун
      // (эга 2026-12-06: 7 кун; сессияда 1 марта).
      if (s.holiday) {
        final bd = await loadSmBasketBirthdays();
        final on = smBasketBirthdayMode(today: smTashkentDate(), own: bd.own, spouse: bd.spouse);
        if (mounted && on != _birthdayBasket) setState(() => _birthdayBasket = on);
      }
    } finally {
      _holidayResolving = false;
    }
  }

  /// «Яқинларингиз…» → мавжуд қариндош қўшиш формаси; қайтгач карточка қайта ҳисобланади.
  Future<void> _openRelativesAdd() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => const RelativesScreen(openAddForm: true),
    ));
    if (mounted) unawaited(_resolveHolidayCards());
  }

  Future<void> _resolveRestaurantsCard() async {
    if (_restaurantsResolving) return;
    _restaurantsResolving = true;
    try {
      final ok = await resolveRestaurantsAccess(
        accessCheck: () async => _restaurantsTester ??= await RestaurantsRepository().hasAccess(),
      );
      if (mounted && ok != _restaurantsAllowed) setState(() => _restaurantsAllowed = ok);
    } catch (e) {
      debugPrint('[Home] RESTAURANTS_ACCESS_CHECK_FAILED: $e');
    } finally {
      _restaurantsResolving = false;
    }
  }

  Map<String, ServiceSpotlightItem> _catalogById() => {
        for (final e in buildHomeServices(context, a: _serviceActions)) e.moduleId: e,
      };

  /// Саватча карточкаси ўрни (эга 2026-11-26; 2026-11-28 дан «Бозорлар»да; 2026-12-06 дан «FOOD City») —
  /// дарвоза [HomeHolidayState.holiday]; туғилган кун режимида — «Туғилган кун саватчаси» ([foodCityHomeCard]).
  /// Эга 2026-12-06 «модул ёпиқ бўлса кўринмасин»: телефондаги охирги ҳолат ([HomeCardHints.basket]) ҳам модул ёпиқ
  /// бўлса карточкани чиқармайди (сервер жавоби келгунча ҳам) — ҳолат ҳисобидаги ўша `isOpenable('supermarket')`.
  HomeLiteCardData? _basketCard() =>
      !_holidayState.holiday || !ServiceConfigHolder.isOpenable('supermarket') ? null : _basketCardData();

  /// Супермаркет карточкаси билан доим бирга чиқадиган карточка (эга 2026-12-01; [HomeMarketsBlock.supermarketBasketCard]).
  /// Эга 2026-12-06: «Менинг ҳафталик харид саватчам» → «FOOD City», босилса Супермаркетнинг «Озиқ-овқат» экрани.
  HomeLiteCardData _basketCardData() => foodCityHomeCard(context, birthday: _birthdayBasket, onTap: _openFoodCity);

  /// FOOD City: Супермаркет карточкасининг ўша дарвозаси ([_openHomeMarket] `supermarket`), кейин «Озиқ-овқат» экрани
  /// тўғридан-тўғри (Супермаркет бош саҳифасисиз; орқага — шу бош саҳифа).
  Future<void> _openFoodCity() async {
    if (!HomeModuleGate.canOpen('supermarket')) {
      HomeModuleGate.onTapBlocked(context, 'supermarket');
      return;
    }
    await openFoodCity(Navigator.of(context), birthday: _birthdayBasket);
  }

  /// Қидирувдаги Супермаркет гуруҳи (эга 2026-12-15): Супермаркет карточкасининг ўша дарвозаси, кейин гуруҳ
  /// тўғридан-тўғри (Аралашдаги каби [openSmGroupDirect]; «Орқага» — шу бош саҳифа).
  Future<void> _openSearchSmGroup(SmGroup group) async {
    if (!HomeModuleGate.canOpen('supermarket')) {
      HomeModuleGate.onTapBlocked(context, 'supermarket');
      return;
    }
    await openSmGroupDirect(Navigator.of(context), groupId: group.id);
  }

  /// Бозор мақсадли фаол байрам (Қурбон ҳайит → Мол бозори) — супермаркет рухсатисиз (эга 2026-11-28).
  HomeLiteCardData? _holidayMarketCard() => holidayMarketCardFor(
        _holidayState.market,
        lang: context.contentLang,
        caption: context.tr('hb_home_market_caption'),
        isVisible: HomeModuleGate.showInGrid,
        onOpen: (t) => openHolidayMarketTarget(context, t),
      );

  // «Суғурта» карточкаси (эга 2026-11-28) — ҳуклар `home_lite_cards.dart` да ([homeInsuranceVisible] / [homeInsuranceCard]).
  // Охирги маълум ҳолат (телефонда) — дарҳол; рақам юкланиб сервер жавоб бергач янгиланади (эга 2026-11-30).
  bool _insuranceVisible = HomeCardHints.insurance;

  HomeController? _homeCtrl;
  String _homePhone = '';

  void _onHomeControllerChanged() {
    final phone = _homeCtrl?.phone ?? '';
    if (!mounted || !homePhoneBecameAvailable(_homePhone, phone)) {
      _homePhone = phone;
      return;
    }
    _homePhone = phone;
    unawaited(_resolveInsuranceCard(refresh: true));
    unawaited(_resolveHolidayCards());
    // Ҳайдовчи роллари ва «Менинг дўконим» ҳам рақамга боғлиқ — аввал рақам бўш пайтда ўқилмай қоларди.
    unawaited(_refreshDriverRoles());
    unawaited(_refreshShopPresence());
    unawaited(_resolveAiChatGate());
    // Телефон сессияси пайдо бўлди — сақланган таклиф коди энди юборилади, ўз ҳаволам ҳолати олинади.
    _syncInviteBonus(phone);
  }

  /// «Таклиф бонуси» (эга 2026-12-26). Икки иш, иккаласи ҳам кутдирмайди ва хато кўрсатмайди:
  /// 1) сақланган таклиф коди (Install Referrer `ava_ref` / App Link `/r/<code>`) → `claimInvite` — бир илова
  ///    очилишида кўпи билан бир уриниш, меҳмонда чақирув йўқ ([InviteClaimRunner]);
  /// 2) ўз ҳаволам ва бонус ҳолати — кеш 24 соатдан эски бўлсагина ([InviteLinkCache.refreshIfStale]).
  void _syncInviteBonus(String phone) {
    unawaited(InviteClaimRunner.run(phone: phone));
    unawaited(InviteLinkCache.refreshIfStale(phone: phone));
  }

  void _onInviteCodeArrived() {
    if (mounted) unawaited(InviteClaimRunner.run(phone: _homeCtrl?.phone ?? _homePhone));
  }

  void _onInviteLinkChanged() {
    if (mounted) setState(() {});
  }

  /// Бош саҳифа карточкаси учун бонус суммаси: сервер шу фойдаланувчи учун ёққан ва кеш янги бўлса; акс ҳолда `null`
  /// (меҳмон, ўчиқ, эскирган кеш — карточка йўқ).
  int? _inviteBonusAmount() {
    final state = InviteLinkCache.visibleFor(context.read<HomeController>().phone);
    return (state != null && state.bonusOn) ? state.amount : null;
  }

  Future<void> _resolveInsuranceCard({bool refresh = false}) async {
    try {
      final phone = context.read<HomeController>().phone;
      // Рақам ҳали бўш — жавоб серверсиз «йўқ» бўларди: сўралмайди, белги бузилмайди (рақам юклангач қайта текширилади).
      if (phone.isEmpty) return;
      final ok = await homeInsuranceVisible(phone, refresh: refresh);
      if (!mounted) return;
      unawaited(HomeCardHints.saveInsurance(ok));
      if (mounted && ok != _insuranceVisible) setState(() => _insuranceVisible = ok);
    } catch (e) {
      debugPrint('[Home] INSURANCE_CARD_CHECK_FAILED: $e');
    }
  }

  List<HomeLiteCardData> _adsServicesCards(UserModel? user) {
    final birthMissing = birthDatePromptVisibleFor(
      hasUser: user != null,
      phoneDigits: phoneDigits(context.read<HomeController>().phone),
      birthDate: user?.birthDate,
    );
    final ids = homeAdsServicesCardIds(
      isVisible: HomeModuleGate.showInGrid,
      viewerBirthDate: user?.birthDate ?? '',
      restaurantsAllowed: _restaurantsAllowed,
      holidayVisible: _holidayState.holiday,
      relativesPromptVisible: _holidayState.showRelativesPrompt,
      birthDatePromptVisible: birthMissing,
      datingBirthHintVisible: birthMissing,
      inviteBonusVisible: _inviteBonusAmount() != null,
    );
    // Карточкалар — `home_ads_services_cards.dart` (эга 2026-12-14: номаълум ID — карточка йўқ; тест қулфлайди).
    return buildHomeAdsServicesCards(context, ids: ids, a: _adsServicesActions(user));
  }

  /// «Суғурта» карточкаси (сервер босқичи очиқ бўлса); `null` — йўқ. Эга 2026-12-19 дан «Транспорт ва логистика»да.
  HomeLiteCardData? _insuranceCard() => _insuranceVisible
      ? homeInsuranceCard(
          context,
          phone: context.read<HomeController>().phone,
          onReturn: () => unawaited(_resolveInsuranceCard(refresh: true)),
        )
      : null;

  /// «Эълон ва хизматлар» ва кўчган «Транспорт» карточкалари (поезд, авиа, суғурта) амаллари — бир манба.
  HomeAdsServicesActions _adsServicesActions(UserModel? user) {
    final catalog = _catalogById();
    return HomeAdsServicesActions(
      openUserInfo: () => openUserInfoScreen(context),
      openVacancies: () => _openGated('jobs', const VacanciesScreen()),
      openTutors: () {
        if (!HomeModuleGate.canOpen('tutors')) {
          HomeModuleGate.onTapBlocked(context, 'tutors');
          return;
        }
        openTutorsSection(
          context,
          phone: context.read<HomeController>().phone,
          onNeedPhone: () => needPhoneForAction(context),
        );
      },
      openRelativesAdd: _openRelativesAdd,
      openDating: _openDating,
      openAds: () => _openGated('jobs', const JobsScreen(kind: AdKind.ad)),
      openLogistics: catalog['logistics']!.onTap,
      openPayTransfers: () => _openPayTransfers(catalog),
      openRestaurants: () => _openRestaurants(lat: user?.address.lat, lng: user?.address.lng),
      // «Поезд чипталари» / «Авиа билетлар» (эга 2026-12-14): дарвоза + босиш қулфи [HomeTravelTicketsOpeners] ичида.
      openRailwayTickets: () => _travelTickets.railway(context),
      openAirTickets: () => _travelTickets.air(context),
      insuranceCard: _insuranceCard(),
      relativesProgress: relativesBonusProgress(
        bonusActive: _holidayState.bonusActive,
        birthdaysCount: _holidayState.birthdays,
      ),
      inviteBonusAmount: _inviteBonusAmount(),
      openInviteShare: () => unawaited(showInviteShareSheet(
        context,
        phone: context.read<HomeController>().phone,
        onNeedPhone: () => needPhoneForAction(context),
      )),
    );
  }

  /// «Поезд чипталари» / «Авиа билетлар» карточкалари: модул дарвозаси + иккинчи босиш қулфи (эга 2026-12-14).
  final _travelTickets = HomeTravelTicketsOpeners();

  /// «Пул ўтказмалари»: битта провайдер ёқилган бўлса — дарҳол ўша илова; бир нечта — танлов варағи.
  Future<void> _openPayTransfers(Map<String, ServiceSpotlightItem> catalog) async {
    final items = [
      for (final id in visiblePayModules(HomeModuleGate.showInGrid))
        if (catalog[id] != null) catalog[id]!,
    ];
    if (items.isEmpty) return;
    if (items.length == 1) {
      items.first.onTap();
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                context.tr('home_lite_pay_sheet_title'),
                style: AvaText.homeCardTitle.copyWith(color: ctx.ava.ink),
              ),
            ),
            for (final it in items)
              ListTile(
                key: ValueKey('home_pay_option_${it.moduleId}'),
                title: Text(it.label),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.of(ctx).pop();
                  it.onTap();
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  List<HomeLiteCardData> _transportCards() {
    final catalog = _catalogById();
    // Сарлавҳа — [kHomeTransportCardTitleKeys] (админ «Ҳудудлар ва хизматлар» билан ягона манба, эга 2026-12-06).
    const meta = <String, (String, String, HomeLiteImageFit)>{
      'intercity': ('home_lite_intercity_caption',
          'assets/images/home/card_intercity_v1.webp', HomeLiteImageFit.cover),
      'local_taxi': ('home_lite_local_taxi_caption',
          'assets/images/home/card_local_taxi_v1.webp', HomeLiteImageFit.cover),
      'marshrut': ('home_lite_marshrut_caption',
          'assets/images/home/card_marshrut_v1.webp', HomeLiteImageFit.cover),
      'yuk_local': ('home_lite_yuk_local_caption',
          'assets/images/home/card_yuk_local_v1.webp', HomeLiteImageFit.cover),
      'yuk_intercity': ('home_lite_yuk_intercity_caption',
          kHomeYukIntercityCardImage, HomeLiteImageFit.cover),
    };
    final ids = homeTransportCardIds(HomeModuleGate.showInGrid, insuranceAvailable: _insuranceVisible);
    // Поезд, авиа, суғурта (эга 2026-12-19: «Эълон ва хизматлар»дан кўчди) — ўша карточкалар ўша амаллар билан
    // ([buildHomeAdsServicesCards]; дарвоза ва босиш қулфи ўзгармаган).
    final moved = {
      for (final c in buildHomeAdsServicesCards(
        context,
        ids: [for (final id in ids) if (kHomeTransportMovedCardIds.contains(id)) id],
        a: _adsServicesActions(_user),
      ))
        c.id: c,
    };
    return [
      for (final id in ids)
        if (moved[id] case final card?)
          card
        else if (catalog[id] != null && meta[id] != null && kHomeTransportCardTitleKeys[id] != null)
          HomeLiteCardData(
            id: id,
            title: context.tr(kHomeTransportCardTitleKeys[id]!),
            caption: context.tr(meta[id]!.$1),
            imagePath: meta[id]!.$2,
            fit: meta[id]!.$3,
            onTap: catalog[id]!.onTap,
          ),
    ];
  }

  // `_openAssistant` олиб ташланди: у фақат эски `AvaQuickActions`
  // катагида ишлатиларди. AVA ёрдамчиси ҳамон очилади — хизматлар
  // рўйхатидаги `chatgpt` банди айнан шу `openAssistantEntry` ни
  // чақиради (`home_services_catalog.dart`).

  /// Фаол буюртма карточкаси босилганда — тегишли кузатиш экрани.
  Future<void> _openActiveOrder(HomeActiveOrder order) async {
    final trip = order.trip;
    switch (order.kind) {
      case ActiveOrderKind.localTaxi:
        if (trip == null) return;
        await _push(
          trip.status == 'searching'
              ? SearchingScreen(
                  from: trip.fromAddr,
                  to: trip.toAddr,
                  taxiType: 'local',
                  tripId: trip.id,
                )
              : LocalTaxiActiveTripScreen(tripId: trip.id),
        );
      case ActiveOrderKind.marshrut:
        if (trip == null) return;
        await _push(MarshrutAcceptedScreen(trip: trip));
      case ActiveOrderKind.restaurant:
        await _push(RestaurantOrderScreen(orderId: order.id));
      case ActiveOrderKind.intercity:
        final prefs = await SharedPreferences.getInstance();
        if (!mounted) return;
        await _push(
          IntercityTaxiScreen(
            autoFrom: prefs.getString('last_intercity_from'),
            autoTo: prefs.getString('last_intercity_to'),
          ),
        );
    }
  }

  /// Улгуржи ёки Хитой бозори — телефон Home subtree'дан узатилади
  /// (`WholesaleMarketScreen` `HomeController` ни ўзи ўқий олмайди).
  /// Ҳар бозор ЎЗ дарвозаси билан (2026-10-07): аввал Хитой бўлимининг
  /// «Ҳаммаси» тугмаси ҳам `wholesale_market` ни текширарди — Улгуржи
  /// ёпилса, ёқиқ Хитой бозори ҳам «Тез кунда» дерди.
  Future<void> _openWholesale(String market) async {
    if (!ServiceConfigHolder.isOpenable(WholesaleProduct.moduleIdFor(market))) {
      _showTezKundaSnack();
      return;
    }
    await _push(_wholesaleMarketScreen(market));
  }

  /// «Бозорлар» блоки карточкаси (STAGE 12) — мавжуд очиш йўллари, дарвоза текшируви билан:
  /// янги 4 бозор → [openMarket] (ўзи `canOpen`/`onTapBlocked`); Уй-жой → [_openGated];
  /// Улгуржи/Хитой → [_openWholesale] (ҳар бири ўз дарвозаси); Заводлар → [_openGated] (`business_map`).
  Future<void> _openHomeMarket(HomeMarketEntry entry) async {
    final taxonomyId = entry.taxonomyMarketId;
    if (taxonomyId != null) {
      await openMarket(context, taxonomyId, push: _push);
      return;
    }
    switch (entry.moduleId) {
      // «Хизматлар бозори» (эга 2026-11-20) — мавжуд хизматлар рўйхати, дарвоза `jobs`.
      case 'jobs':
        await _openGated('jobs', const JobsScreen(kind: AdKind.service));
      case 'realty':
        await _openGated('realty', const RealtyScreen());
      case 'wholesale_market':
        await _openWholesale(WholesaleProduct.marketWholesale);
      case 'china_market':
        await _openWholesale(WholesaleProduct.marketChina);
      // «Заводлар» (эга 2026-11-28): аввалги алоҳида бўлимдаги йўл — `business_map` дарвозаси.
      case 'business_map':
        await _openGated('business_map', const FactoriesScreen());
      // «AVA Супермаркет» (эга 2026-12-03, 12-01 қарори бекор): модул ёпиқ ҳудудда кўринмайди ва очилмайди —
      // бошқа бозорлар каби «Ҳудудлар ва хизматлар» дарвозаси; эга 2026-12-06: админга ҳам истисно йўқ.
      case 'supermarket':
        if (!HomeModuleGate.canOpen('supermarket')) {
          HomeModuleGate.onTapBlocked(context, 'supermarket');
          return;
        }
        await openSupermarket(context);
      // «Тилла бозори» (эга 2026-12-18): ўз экранлари; дарвоза `gold_market` — openGoldMarket ичида.
      case 'gold_market':
        await openGoldMarket(context, push: _push);
    }
  }

  /// Аҳоли бозори бўлимидаги қатор — АЙНАН ўша эълоннинг тафсилоти.
  ///
  /// Илгари бу ерда эълон объекти `(_)` билан ташлаб юбориларди ва
  /// модулнинг умумий рўйхати очиларди — фойдаланувчи босган эълонини
  /// рўйхатдан қайтадан қидиришга мажбур эди.
  Future<void> _openMarketAd(AdModel ad, List<AdModel> shelf) async {
    if (!ServiceConfigHolder.isOpenable('cheap_products_home')) {
      _showTezKundaSnack();
      return;
    }
    // Тафсилот эмас — Аралаш бозор рўйхати, босилган эълон биринчи ўринда
    // (эга, 2026-11-03). Тафсилот рўйхатдаги карточка босилганда очилади.
    await _push(CheapProductsScreen(pinnedAd: ad));
  }

  /// Бош саҳифадаги Аралаш бўлимидаги AVA маҳсулоти — эълон каби: бозор
  /// рўйхати, шу маҳсулот биринчи ўринда (эга, 2026-11-03).
  Future<void> _openMarketPlatform(PlatformProduct product) async {
    if (!ServiceConfigHolder.isOpenable('cheap_products_home')) {
      _showTezKundaSnack();
      return;
    }
    await _push(CheapProductsScreen(pinnedPlatform: product));
  }

  /// Бўлимдаги маҳсулот — тўғридан-тўғри тафсилот саҳифаси.
  Future<void> _openWholesaleProduct(
    WholesaleProduct product,
    List<WholesaleProduct> shelf,
  ) async {
    if (!ServiceConfigHolder.isOpenable(
        WholesaleProduct.moduleIdFor(product.market))) {
      _showTezKundaSnack();
      return;
    }
    // Орқага — шу маҳсулот бозорига (Улгуржи / Хитой), асосий экранга эмас.
    await _pushOverMarket(
      _wholesaleMarketScreen(product.market),
      () => _push(
        WholesaleProductDetailScreen(product: product, catalog: shelf),
      ),
    );
  }

  /// Аралаш бўлимидаги Уй-жой эълони: орқага — Уй-жой бозори, яна орқага — асосий экран (8-босқич).
  Future<void> _openAralashRealty(RealtyListing listing) async {
    if (!ServiceConfigHolder.isOpenable('realty')) {
      _showTezKundaSnack();
      return;
    }
    await _pushOverMarket(const RealtyScreen(), () => _push(RealtyDetailScreen(listing: listing)));
  }

  /// Уй тасмаларидаги `tv_shop_items` маҳсулоти: тафсилот ЎЗ бозори устида (орқага — бозор, яна орқага — асосий
  /// экран). Бозорсиз (ўз дўкони) — Аралаш бозор устида. Дарвоза: таксономиядаги `moduleId` ([openMarket] каби).
  Future<void> _openHomeShopItem(TvShopItem item, List<TvShopItem> shelf) async {
    Future<void> detail() => _push(
          TvShopItemDetailScreen(item: item, showShopButton: true, similarPool: shelf, source: 'home'),
        );
    final marketId = item.market.trim();
    MarketDef? def;
    if (marketId.isNotEmpty) {
      try {
        def = (await MarketTaxonomyRepository.load()).market(marketId);
      } catch (e) {
        debugPrint('[Home] MARKET_TAXONOMY_LOAD_FAILED market=$marketId: $e');
      }
      if (!mounted) return;
    }
    if (def == null) {
      if (!ServiceConfigHolder.isOpenable('cheap_products_home')) {
        _showTezKundaSnack();
        return;
      }
      await _pushOverMarket(const CheapProductsScreen(), detail);
      return;
    }
    if (!HomeModuleGate.canOpen(def.moduleId)) {
      HomeModuleGate.onTapBlocked(context, def.moduleId);
      return;
    }
    await _pushOverMarket(MarketScreen(marketId: marketId), detail);
  }

  Widget _wholesaleMarketScreen(String market) => WholesaleMarketScreen(
        userPhone: canonicalPhoneId(context.read<HomeController>().phone),
        market: market,
      );

  /// AVA товари — Улгуржи бозорнинг бир қисми, шунинг учун Улгуржи
  /// дарвозаси (алоҳида «AVA дўкони» модули 2026-10-07 дан йўқ).
  Future<void> _openPlatformProduct(
    PlatformProduct product,
    List<PlatformProduct> shelf,
  ) async {
    if (!ServiceConfigHolder.isOpenable(
        WholesaleProduct.moduleIdFor(WholesaleProduct.marketWholesale))) {
      _showTezKundaSnack();
      return;
    }
    // AVA товари Улгуржи бозорнинг бир қисми — орқага шу бозорга.
    await _pushOverMarket(
      _wholesaleMarketScreen(WholesaleProduct.marketWholesale),
      () => openPlatformProductDetail(context, product, shelf),
    );
  }

  /// Юқори қатордаги ҳудуд тугмаси (D-GEO-1, 1-такомиллаштириш): ФАОЛ
  /// ҳудудни танлайди — профил (яшаш жойи) ЎЗГАРМАЙДИ. Аввал бу тугма
  /// `ZoneSelectScreen` орқали профилни қайта ёзарди (geo аудит).
  Future<void> _openRegionPicker() async {
    await showGeoSelectorSheet(
      context,
      current: _locationArea,
      onChangeHome: _openHomeZonePicker,
    );
  }

  /// Яшаш жойини ўзгартириш — профилга ёзилади (эски йўл).
  Future<void> _openHomeZonePicker() async {
    final uid = phoneDigits(context.read<HomeController>().phone);
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) => ZoneSelectScreen(
          uid: uid,
          allowCancel: true,
          onDone: () => Navigator.of(ctx).pop(),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final home = context.watch<HomeController>();
    final uid = phoneDigits(home.phone);
    final userRepo = context.read<UserRepository>();

    // Совуқ ишга туширишда телефон кечроқ тайёр бўлади — тайёр бўлганда
    // ҳайдовчи/курьер ҳолати бир марта юкланади.
    if (!_driverRolesLoaded && !_driverRolesLoading && uid.length >= 9) {
      _driverRolesLoading = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _refreshDriverRoles().whenComplete(() => _driverRolesLoading = false);
      });
    }
    // Телефон тайёр бўлгач (ёки алмашгач) ўқилмаганлар оқимини улаш.
    if (uid.length >= 9 && _unreadPhone != uid) {
      _unreadPhone = uid;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_syncUnread());
      });
    }
    // Рағбат (эга 2026-11-02): янги фойдаланувчига табрик / машина таклифи — сессияда бир марта.
    if (uid.length >= 9 && !_incentiveFlowStarted) {
      _incentiveFlowStarted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        // Биринчи очилиш навбати ([_runFirstOpenSequence]) шу оқим тугашини кутади.
        unawaited(IncentiveOffersFlow.run(context, uid).whenComplete(() {
          if (!_incentiveDone.isCompleted) _incentiveDone.complete();
        }));
      });
    }

    // Илова/саҳифа кўринадими (устида саҳифа, splash, фон) — «Хабарлар» белгиси тингловчиси учун ([_appLive]).
    return HomeLiveProbe(
      live: _appLive,
      child: Scaffold(
      backgroundColor: context.ava.bg,
      // Белги ўзгарганда фақат меню қайта чизилади, бутун саҳифа эмас.
      // Клавиатура очиқ вақтида меню яширилади (чат/қидирувда жой егани учун).
      bottomNavigationBar: avaNavHiddenByKeyboard(context)
          ? null
          : ListenableBuilder(
              listenable: _unread,
              builder: (context, _) => AvaBottomNav(
                current: _tab,
                onTap: _onNavTap,
                messagesBadge: _unread.total,
              ),
            ),
      body: AvaTabShell(
        current: _tab,
        onBackToHome: () => _selectTab(AvaNavTab.home),
        tabBuilder: _buildTab,
        // Робот патрули (эга 2026-12-18) — фақат «Бош» таби кўринаётганда (таб тикери бўйича).
        home: AvaBubbleScope(
        patrol: true,
        patrolTop: _robotPatrolTop,
        // «Бош» таби кўринадими (таб тикери + илова ҳолати) — жонли тингловчилар учун ([_homeLive], эга 2026-12-19).
        child: HomeLiveProbe(
        live: _homeLive,
        child: Stack(
        fit: StackFit.expand,
        children: [
          const HomeAliveBackground(),
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                if (!home.hasInternet) const NoInternetBanner(),
                Expanded(
                  child: StreamBuilder<UserModel?>(
                    stream: _userStreamFor(userRepo, uid),
                    builder: (context, userSnap) {
                      final user = userSnap.data;
                      _user = user;
                      _maybeApplyUserGeo(user);
                      // Oxirgi tranzaksiya Wallet ekranida; Home faqat balans
                      // (users.bonusBalance) — wallet_ledger stream yo'q.
                      return RefreshIndicator(
                        color: context.ava.brandText,
                        onRefresh: _refreshHome,
                        // Пастдаги бўлимлар ўз сўровларини кўринишга яқинлашганда бошлайди (эга 2026-12-19 «розиман
                        // тузат», аудит A6 SP-1): скролл ва ўлчам ўзгариши [HomeLazyScope] орқали текширилади.
                        child: NotificationListener<Notification>(
                          onNotification: _lazyRecheck.onNotification,
                          child: HomeLazyScope(
                            recheck: _lazyRecheck,
                            child: CustomScrollView(
                    controller: _homeScroll,
                    // Бўлим кам бўлса ҳам тортиб янгилаш ишлайверсин.
                    physics: const AlwaysScrollableScrollPhysics(),
                    cacheExtent: 320,
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          MediaQuery.sizeOf(context).width < 360 ? 12 : 16,
                          0,
                          MediaQuery.sizeOf(context).width < 360 ? 12 : 16,
                          0,
                        ),
                        sliver: SliverList(
                          delegate: SliverChildListDelegate(
                            [
                              Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Фаол ҳайдовчилик/курьерлик ёзуви — локация матнининг айнан
                            // тагида (эга, 2026-10-15).
                            AvaTopBar(
                              onPickRegion: _openRegionPicker,
                              subline: _driverRoles.hasAnyActiveRole
                                  ? ActiveRolesStrip(
                                      roles: _driverRoles,
                                      onTap: _openProfileTab,
                                    )
                                  : null,
                            ),
                            // Мижоз тасдиғи (D2/D7): курьер «олдим/етказдим»
                            // деганидан кейин мижоз ўз қурилмасида тасдиқлайди.
                            // Бўш бўлса ёки сервер жавобермаса — жой эгалламайди.
                            const CustomerConfirmBanner(),
                            _ActiveOrderSlot(onOpen: _openActiveOrder),
                            // Тепа карусел (эга 2026-11-30): пастдаги банерлар ўлчамида; ҳамён — битта слайд (ўша баландликда,
                            // алмашганда пастдаги мазмун қимирламайди), кейин расм ва админ матни навбат билан.
                            const SizedBox(
                              key: ValueKey('home_ticker_top_gap'),
                              height: kHomeWalletTickerGap,
                            ),
                            KeyedSubtree(
                              key: _tourCarouselKey,
                              child: StreamBuilder<List<HomeTickerAd>>(
                              stream: _tickerStreamFor(context.read<HomeTickerRepository>()),
                              builder: (context, snap) => ValueListenableBuilder<List<HomeBannerPaidAd>>(
                                valueListenable: _tickerPaid,
                                builder: (context, paid, _) => HomeTopCarousel(
                                  walletReveal: _walletReveal,
                                  hold: _tourWalletHold,
                                  showAdvertise: _tourAdHold,
                                  texts: snap.data ?? const <HomeTickerAd>[],
                                  paid: paid,
                                  paidEligible: _tickerPaidEligible,
                                  // Пастдаги банерлар каби: дўкон/бизнес, бўлмаса ташқи ҳавола; «▶ Видео» — AVAGram.
                                  onOpenPaid: _openHomeBanner,
                                  onVideo: _openHomeBannerVideo,
                                  // «Реклама бериш» маркази, «Бош экран тепа банери» танланган.
                                  onAdvertise: () => _push(const AdCenterScreen(initial: AdPlacementKind.homeTopTicker)),
                                  wallet: WalletCard(
                                    fillHeight: true,
                                    balanceAmount: formatPrice(user?.walletDisplayTotal ?? 0),
                                    balanceCurrency: kCurrencySum,
                                    lastTxAmount: '—',
                                    displayName: _displayName(context, user, home),
                                    dateText: _todayText(context),
                                    locationText: ServiceConfigHolder.districtLabel,
                                    lastTxIsCredit: null,
                                    onHistoryTap: () async {
                                      await openWalletScreen(context);
                                      if (mounted) {
                                        _onHomeResurface(revealWallet: true);
                                      }
                                    },
                                  ),
                                ),
                              ),
                            ),
                            ),
                            // Қидирув — баннердан кейин (эга 2026-11-20 «енгил дизайн»): иконка майдон ичида.
                            const SizedBox(height: 12),
                            KeyedSubtree(
                              key: _searchCeilingKey,
                              child: HomeGlobalSearchBar(
                                key: const ValueKey('home_global_search_top'),
                                focusNode: _searchFocus,
                                // «Уста чақириш» (аудит №4): дарвоза ёпиқ бўлса
                                // `null` — карточка умуман чиқмайди.
                                onIntent: ServiceConfigHolder.isOpenable(
                                        'demand_intent')
                                    ? _openIntent
                                    : null,
                                onOpenEntry: _openSearchEntry,
                                onOpenClip: (clip) => _push(
                                  TvMarketFeedScreen(initialClip: clip),
                                ),
                                onOpenSupermarket: _openSearchSmGroup,
                                resultsOpen: _searchResultsOpen,
                              ),
                            ),
                            // «Бозорлар» (эга 2026-11-20): 11 карточка эга тартибида, ҳар бири ўз дарвозаси билан.
                            // Эга 2026-11-28: саватча карточкаси Супермаркетдан кейин, «Заводлар» Улгуржидан кейин; «Аралаш бозор» карточкаси йўқ.
                            KeyedSubtree(
                              key: _tourMarketsKey,
                              child: HomeMarketsBlock(onOpen: _openHomeMarket, basketCard: _basketCard(), supermarketBasketCard: _basketCardData(), holidayMarketCard: _holidayMarketCard(),
                              crowdCeilingKey: _searchCeilingKey,
                              // Қидирув натижалари очиқ ёки тур очиқ (эга 2026-12-17) — одамчалар тўхтайди.
                              crowdPaused: _crowdPaused,
                              // Тур очиқ — одамчалар ва гаплари умуман кўринмайди (2026-12-17 веб текшируви: ② да
                              // тўхтаган одамчалар ва гап ёритилган Супермаркет карточкаси устида қоларди).
                              crowdHidden: _tourActive,
                              // Эга 2026-12-06: одамчалар фойдаланувчини исми билан чақиради.
                              viewerName: _viewerName(user, home),
                              viewerGender: _viewerGender(user, home),
                              // «Барча хизматлар ›» (эга 2026-11-28: «интерфейс ёзувига айлантир ва Бозорлар сарлавҳаси
                              // қаторига ўнг томонига чеккага жойлаштир»): алоҳида қатор олиб ташланди — «Бозорлар»
                              // сарлавҳаси қаторининг ўнг четида матн-ҳавола (битта). Босилса — барча модуллар эски
                              // расмлари билан. Дарвоза: биронта кўринадиган хизмат бўлмаса — ҳавола йўқ.
                              titleTrailing: HomeAllServicesHeader(
                                items: homeRowServices(buildHomeServices(
                                  context,
                                  a: _serviceActions,
                                )),
                                onTap: _openAllServices,
                              ),
                              titleTrailingLabel: context.tr(kHomeAllServicesTitleKey),
                            ),
                            ),
                            // Реклама каруселлари (эга 2026-11-28): «Бозорлар» / «Эълон ва хизматлар» / «Транспорт» дан кейин.
                            _adCarousel(HomeAdPlacement.markets),
                            // Аралаш маҳсулот тасмаси — «Бозорлар»дан кейин (эга 2026-11-20 қайтарилди; аввалгидек).
                            if (HomeModuleGate.showInGrid(
                                'cheap_products_home')) ...[
                              const SizedBox(height: kHomeSectionGap),
                              HomeMarketSection(
                                key: _sectionKey(
                                    'market_${GeoContext.homeScopeFor('cheap_products_home').key}'),
                                onOpenAll: () => _openModule(
                                  HomeModulesCatalog.byId(
                                      'cheap_products_home'),
                                ),
                                // Бозор рўйхати, босилган карточка биринчи
                                // ўринда (эга, 2026-11-03).
                                onOpenAd: _openMarketAd,
                                onOpenPlatform: _openMarketPlatform,
                                // Улгуржи/Хитой маҳсулоти — ўша бозор устида тафсилот,
                                // орқага бозор, яна орқага асосий экран (эга, 2026-11-13).
                                onOpenWholesale: _openWholesaleProduct,
                                // Уй-жой эълони — Уй-жой бозори устида (8-босқич, 2026-11-15).
                                onOpenRealty: _openAralashRealty,
                                // Бозорлар / ўз дўкони маҳсулоти — ўз бозори устида (эга 2026-11-16).
                                onOpenShopItem: _openHomeShopItem,
                              ),
                            ],
                            // Эга 2026-11-29: «Эълон ва хизматлар» олдида 4-карусел (доим; реклама бўлмаса намуна расмлар).
                            _adCarousel(HomeAdPlacement.beforeServices),
                            // «Эълон ва хизматлар» (эга 2026-11-20).
                            KeyedSubtree(
                              key: _tourServicesKey,
                              child: HomeLiteSection(
                                key: const ValueKey('home_section_ads_services'),
                                title: context.tr(kHomeAdsServicesSectionTitleKey),
                                cards: _adsServicesCards(user),
                              ),
                            ),
                            _adCarousel(HomeAdPlacement.services),
                            // «Транспорт ва логистика» (эга 2026-11-20). Халқаро такси/юк — кейинга.
                            KeyedSubtree(
                              key: _tourTransportKey,
                              child: HomeLiteSection(
                                key: const ValueKey('home_section_transport'),
                                title: context.tr(kHomeTransportSectionTitleKey),
                                cards: _transportCards(),
                              ),
                            ),
                            _adCarousel(HomeAdPlacement.transport),
                            // Ресторанлар тасмаси (кафе карточкалари, «Уй таоми» белгиси) — аввалгидек (эга 2026-11-20 «б»), [kHomeShowRestaurantsStrip].
                            if (kHomeShowRestaurantsStrip) ...[
                              const SizedBox(height: kHomeSectionGap),
                              HomeRestaurantsSection(
                                key: _sectionKey('restaurants'),
                                userLat: user?.address.lat,
                                userLng: user?.address.lng,
                                onOpenAll: () => _openRestaurants(
                                  lat: user?.address.lat,
                                  lng: user?.address.lng,
                                ),
                                onOpenRestaurant: (r) => _push(
                                  RestaurantScreen(
                                    restaurant: r,
                                    userLat: user?.address.lat,
                                    userLng: user?.address.lng,
                                  ),
                                ),
                              ),
                            ],
                            // «Янги эълонлар» (аввал «Яқиндаги эълонлар») — мазмуни ва хатти-ҳаракати
                            // ўзгармаган: эълонлар + янги уй ошпази + бозор/уй-жой қўшимчалари.
                            if (kHomeShowNewAdsStrip && HomeModuleGate.showInGrid('jobs')) ...[
                              const SizedBox(height: kHomeSectionGap),
                              HomeAdsSection(
                                key: _sectionKey(
                                    'ads_ad_${GeoContext.homeScopeFor('jobs').key}'),
                                adType: 'ad',
                                titleKey: 'home_section_ads',
                                onOpenAll: () => _openGated(
                                  'jobs',
                                  const JobsScreen(kind: AdKind.ad),
                                ),
                                // АЙНАН босилган эълон тепага чиқади ва
                                // ажратиб кўрсатилади.
                                onOpenAd: (ad) => _openGated(
                                  'jobs',
                                  JobsScreen(
                                    kind: AdKind.ad,
                                    highlightAdId: ad.id,
                                  ),
                                ),
                                // Янги вакансия (≤ 1 кун) — шу тасмада ҳам (эга 2026-11-28).
                                onOpenVacancy: (ad) => _push(VacancyDetailScreen(ad: ad)),
                                onOpenShopItem: _openHomeShopItem,
                                onOpenRealty: _openAralashRealty,
                                onOpenRestaurant: (r) => _push(
                                  RestaurantScreen(
                                    restaurant: r,
                                    userLat: user?.address.lat,
                                    userLng: user?.address.lng,
                                  ),
                                ),
                              ),
                            ],
                            // EV, Бизнес харитаси, AVAGram бўлимлари — аввалгидек (эга 2026-11-20 қайтарилди).
                            if (HomeModuleGate.showInGrid('ev_charging')) ...[
                              const SizedBox(height: kHomeSectionGap),
                              HomeEvSection(
                                key: _sectionKey('ev'),
                                userLat: user?.address.lat,
                                userLng: user?.address.lng,
                                onOpenMap: () =>
                                    _push(const EvChargingMapScreen()),
                              ),
                            ],
                            // Бизнес харитаси (2026-10-23, эга): ҳамма турдаги объектлар битта харитада.
                            // Дарвоза `business_map` — admin ёқмагунча яширин (OFF → пилот → ҳамма).
                            if (HomeModuleGate.showInGrid('business_map')) ...[
                              const SizedBox(height: kHomeSectionGap),
                              HomeBusinessSection(
                                key: _sectionKey('business_map'),
                                // GPS бўлса шу жой, бўлмаса бутун мамлакат (эга, 2026-10-23) — профил манзили ишлатилмайди.
                                onOpenMap: () => _openGated(
                                    'business_map', const BusinessMapScreen()),
                                onAddMine: () => _openMyBusinesses(),
                              ),
                            ],
                            if (HomeModuleGate.showInGrid('tv_market')) ...[
                              const SizedBox(height: kHomeSectionGap),
                              HomeAvagramSection(
                                key: _sectionKey(
                                    'avagram_${GeoContext.homeScopeFor('tv_market').key}'),
                                onOpenAll: () =>
                                    _push(const TvMarketFeedScreen()),
                                onOpenClip: (clip) => _push(
                                  TvMarketFeedScreen(initialClip: clip),
                                ),
                              ),
                            ],
                          ],
                        ),
                            ],
                          ),
                        ),
                      ),
                      const SliverToBoxAdapter(child: SizedBox(height: 16)),
                    ],
                            ),
                          ),
                        ),
                      );
                },
              ),
            ),
          ],
        ),
          ),
          Positioned(
            top: MediaQuery.paddingOf(context).top + 6,
            right: 0,
            width: 48,
            height: 48,
            child: const _HomeShareButton(),
          ),
        ],
      ),
      ),
      ),
      ),
      ),
    );
  }
}

/// Фаол буюртма карточкаси учун жой.
///
/// Телефонни controller'га боғлайди ва фақат шу қисм қайта қурилади —
/// буюртма ҳолати ўзгарганда бутун бош саҳифа rebuild бўлмайди.
class _ActiveOrderSlot extends StatelessWidget {
  const _ActiveOrderSlot({required this.onOpen});

  final Future<void> Function(HomeActiveOrder order) onOpen;

  @override
  Widget build(BuildContext context) {
    final phone = phoneDigits(context.select<HomeController, String>(
      (c) => c.phone,
    ));
    final orders = context.watch<ActiveOrdersController>();
    // `bind` такрор чақирилса ҳам ичида телефон ўзгармаса ҳеч нарса
    // қилмайди, шунинг учун build'дан чақириш хавфсиз.
    orders.bind(phone);

    final primary = orders.primary;
    if (primary == null) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ActiveOrderCard(
        order: primary,
        extraCount: orders.extraCount,
        onTap: () => onOpen(primary),
      ),
    );
  }
}

/// Карталар устида 48×48 ⋮ — алоҳида қатор йўқ; touch фақат шу квадрат.
class _HomeShareButton extends StatefulWidget {
  const _HomeShareButton();

  @override
  State<_HomeShareButton> createState() => _HomeShareButtonState();
}

class _HomeShareButtonState extends State<_HomeShareButton> {
  static const _navy = Color(0xFF0A2540);

  Future<void> _openMenu() async {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final origin = box.localToGlobal(Offset.zero);
    final size = box.size;
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        origin.dx + size.width - 220,
        origin.dy + size.height,
        origin.dx + size.width,
        origin.dy + size.height + 8,
      ),
      items: [
        PopupMenuItem(
          value: 'share',
          // Ёрлиқ узун тилларда (рус) менюга сиғмай оверфлоу берарди —
          // Flexible + 2 қатор ҳар қандай тил/шрифт ўлчамида сиғдиради.
          child: Row(
            children: [
              const Icon(Icons.share_rounded, color: _navy, size: 20),
              const SizedBox(width: 10),
              Flexible(
                child: Text(context.tr('app_share_title'), maxLines: 2),
              ),
            ],
          ),
        ),
      ],
    );
    if (!mounted) return;
    if (selected != 'share') return;
    final ok = await shareAvaApp(context);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('app_share_failed'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: _openMenu,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: Colors.transparent,
            shape: BoxShape.circle,
          ),
          child: const Stack(
            alignment: Alignment.center,
            children: [
              Icon(
                Icons.more_vert_rounded,
                color: Color(0xE6FFFFFF),
                size: 38,
              ),
              Icon(
                Icons.more_vert_rounded,
                color: _navy,
                size: 32,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Телефон киритилмаган — амални бажариб бўлмайди, профилга юборамиз.
///
/// Илгари бу `_HomeBottomNav` синфининг статик методи эди; пастки меню
/// `AvaBottomNav` билан алмаштирилгач, ёрдамчилар шу ерга кўчди.
void needPhoneForAction(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(context.tr('need_phone_profile')),
      duration: const Duration(seconds: 3),
    ),
  );
  unawaited(openProfileScreen(context));
}

/// Ҳамён экрани.
///
/// Ҳамён пастки менюда йўқ; уни бош саҳифадаги ҳамён банери, AVA AI ва EV
/// ичидаги «тўлдириш» чақиради.
Future<void> openWalletScreen(BuildContext context) =>
    openWalletScreenFor(context, context.read<HomeController>().phone);

/// Ҳамён экрани берилган телефон бўйича — `HomeController` йўқ жойлар учун (AVA AI нишони `wallet.home`,
/// эга 2026-12-15); [openWalletScreen] ҳам шуни чақиради (битта очувчи).
Future<void> openWalletScreenFor(BuildContext context, String rawPhone) async {
  final phone = phoneDigits(rawPhone);
  if (phone.length < 9) {
    needPhoneForAction(context);
    return;
  }
  await Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => WalletScreen(phone: phone)),
  );
}

/// Кабинет (профил) экрани.
Future<void> openProfileScreen(BuildContext context) async {
  await Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => const ProfileScreen()),
  );
}

/// Телефон рақами пайдо бўлди ёки ўзгарди (бўш эмас) — телефонга боғлиқ карточкаларни қайта текшириш керак.
bool homePhoneBecameAvailable(String previous, String next) => next.isNotEmpty && next != previous;

/// Фойдаланувчи исми: `users/{phone}.name` ([UserModel.name]); ҳужжат йўқ ёки унда исм бўш бўлса — қурилмадаги
/// `user_name` ([HomeController.name]); иккаласи ҳам бўш — `''` (исмсиз салом). Bug 2026-12-17: `name` майдонисиз
/// ҳужжатда `UserModel.name` бўш сатр — аввалги `user?.name ?? home.name` қурилмадаги исмга ҳеч қачон ўтмасди.
String homeViewerName(String? docName, String deviceName) {
  final fromDoc = (docName ?? '').trim();
  return fromDoc.isNotEmpty ? fromDoc : deviceName.trim();
}
