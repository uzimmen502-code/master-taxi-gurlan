// Web: фойдаланувчи иловаси. Бир хостда админ билан: `scripts/build_combined_web.ps1`
// → `/` бу entry, `/admin/` — `main_admin.dart` (firebase.json: public = build/hosting).

import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'firebase_options.dart';
import 'l10n/app_localizations.dart';
import 'repositories/analytics_repository.dart';
import 'repositories/bread_repository.dart';
import 'repositories/carpet_wash_orders_repository.dart';
import 'repositories/agro_pickup_orders_repository.dart';
import 'repositories/chat_repository.dart';
import 'repositories/collection_tasks_repository.dart';
import 'repositories/provider_presence_repository.dart';
import 'repositories/delivery_routes_repository.dart';
import 'repositories/driver_repository.dart';
import 'repositories/ev_station_repository.dart';
import 'repositories/entertainment_repository.dart';
import 'repositories/intercity_bookings_repository.dart';
import 'repositories/intercity_rides_repository.dart';
import 'repositories/inventory_repository.dart';
import 'repositories/jobs_repository.dart';
import 'repositories/home_ticker_repository.dart';
import 'repositories/news_repository.dart';
import 'repositories/sell_offers_repository.dart';
import 'repositories/marshrut_driver_repository.dart';
import 'repositories/orders_repository.dart';
import 'repositories/queue_repository.dart';
import 'repositories/rides_repository.dart';
import 'repositories/schedules_repository.dart';
import 'repositories/settings_repository.dart';
import 'repositories/trips_repository.dart';
import 'repositories/user_repository.dart';
import 'services/admin_service.dart';
import 'services/user_role_sync.dart';
import 'services/daily_report_service.dart';
import 'services/fcm_service.dart';
import 'services/device_transfer_inbox_service.dart';
import 'services/background_gps_service.dart';
import 'services/location_service.dart';
import 'services/notification_delivery.dart';
import 'services/notification_service.dart';
import 'features/dating/services/dating_youth_promo_service.dart';
import 'core/app_check_bootstrap.dart';
import 'core/geo/geo_context.dart';
import 'core/navigation/app_route_observer.dart';
import 'core/navigation/home_screen_resolver.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/app_launch_splash.dart';
import 'features/ad_center/ad_center_screen.dart';
import 'features/splash_ad/splash_ad_actions.dart';
import 'features/splash_ad/splash_ad_cache.dart';
import 'features/splash_ad/splash_ad_prefetcher.dart';
import 'core/widgets/zone_gate.dart';
import 'features/home/screens/home_screen.dart';
import 'features/home/controllers/home_card_hints.dart';
import 'features/supermarket/data/holiday_repository.dart' show HolidayCatalogCache;
import 'core/utils/formatters.dart';
import 'features/onboarding/screens/auth_restore_screen.dart';
import 'features/qr_login/services/qr_web_auth.dart';
import 'features/onboarding/screens/guest_intro_screen.dart';
import 'features/onboarding/screens/language_select_screen.dart';
import 'services/anon_session_service.dart';
import 'features/ads/repositories/ads_repository.dart';
import 'features/ads/services/ads_storage_service.dart';
import 'core/l10n/locale_notifier.dart';
import 'core/passenger_cancel_rules_holder.dart';
import 'core/app_version_gate.dart';
import 'core/service_config_holder.dart';
import 'core/widgets/app_version_gate_view.dart';
import 'core/utils/firestore_crash_guard.dart';
import 'services/deferred_settlement_queue.dart';
import 'utils/locale_utils.dart';
import 'features/my_shop/install_referrer_link.dart';
import 'features/my_shop/pending_shop_link.dart';
import 'features/assistant/floating/ava_bubble_controller.dart'
    show AvaBubbleController, AvaBubbleModules, AvaBubbleScope;
import 'features/assistant/floating/ava_bubble_overlay.dart' show AvaBubbleOverlay;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Дўкон ҳаволаси (`/?shop=<id>`) — бош саҳифа очилгач шу дўкон очилади (5-босқич, фақат веб).
  PendingShopLink.captureFromUrl();
  // Android App Links: `https://master-taxi-gurlan.web.app/s/<id>` иловани очса (cold start ҳам, ишлаб турганда
  // ҳам) — ўша навбатга тушади. Оқим бошланғич ҳаволани ҳам беради. Вебда чақирилмайди (веб — юқоридаги қатор).
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    PendingShopLink.listenAppLinks(AppLinks().uriLinkStream);
  }
  // Firestore veb SDK "Unexpected state" bug'idan avto-tiklash (faqat web).
  installFirestoreCrashGuard();

  // —— Stage A: birinchi frame uchun majburiy ——
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  // App Check (ega 2026-12-06): faqat Android; xato ishga tushishni to'xtatmaydi.
  await AppCheckBootstrap.activate();

  if (!kIsWeb) {
    FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError;
    PlatformDispatcher.instance.onError = (error, stack) {
      FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
      return true;
    };
  }

  FirebaseFirestore.instance.settings = Settings(
    persistenceEnabled: true,
    cacheSizeBytes: kIsWeb
        ? Settings.CACHE_SIZE_UNLIMITED
        : 48 * 1024 * 1024,
  );

  final prefs = await SharedPreferences.getInstance();
  final languageSelected = prefs.containsKey('saved_language');
  // Til sinxron — MaterialApp birinchi kadrdanoq to'g'ri tilda (null oyna yo'q).
  final initialLocale = LocaleUtils.effectiveLocaleFrom(prefs);
  final onboarding = prefs.getBool('onboarding_done') ?? false;
  final firebaseUser = FirebaseAuth.instance.currentUser;
  final hasFirebaseAuth = firebaseUser != null;
  final isAnonymousAuth = firebaseUser?.isAnonymous ?? false;
  final storedPhone = phoneDigits(prefs.getString('user_phone') ?? '');
  final isReturningUser = onboarding || storedPhone.length >= 12;
    if (!kIsWeb) {
      unawaited(FirebaseCrashlytics.instance.setCustomKey('surface', 'mobile'));
      final crashId = (prefs.getString('userId') ?? storedPhone).trim();
      if (crashId.isNotEmpty) {
        unawaited(FirebaseCrashlytics.instance.setUserIdentifier(crashId));
      }
    }

  // Deferred deep link: Play'дан дўкон ҳаволаси билан ўрнатилган бўлса — биринчи очилишда ўша дўкон
  // (Install Referrer, бир марта, async + timeout — бошланишни кутдирмайди). Фақат Android.
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    unawaited(InstallReferrerLink.checkOnce(
      prefs: prefs,
      freshInstall: !languageSelected && !isReturningUser,
    ));
  }

  // Sessiya yo'qolsa (APK yangilash) — kod bilan qayta tasdiqlash kerak.
  if (isReturningUser && !hasFirebaseAuth) {
    await prefs.setBool('phone_reverified', false);
  }

  // Module gating — oxirgi kesh; Firestore refresh Home post-frame'da.
  await ServiceConfigHolder.loadCacheOnly();
  // Бош экран карточкалари (Супермаркет, саватча) — охирги маълум ҳолат, дарҳол кўрсатиш учун (эга 2026-11-30).
  await HomeCardHints.load();
  await HolidayCatalogCache.restore();
  // Фаол ҳудуд ва модул танловлари (D-GEO-1) — фақат SharedPreferences.
  await GeoContext.load();

  // Minimal versiya darvozasi — kesh'dan (tarmoqsiz, tez). Tarmoq
  // yangilanishi splash tugagach (`_deferredMobileBootstrap`).
  await AppVersionGate.loadCacheOnly();

  // Splash реклама (эга 2026-11-28): ФАҚАТ маҳаллий кеш (prefs + файл) — тармоқ кутилмайди.
  // Кейинги очилиш учун креатив splash тугагач олдиндан юкланади (`SplashAdPrefetcher`).
  final splashLaunch = await SplashAdCache.instance
      .loadForLaunch(now: DateTime.now(), districtId: GeoContext.active.districtId, regionId: GeoContext.active.regionId)
      .timeout(const Duration(milliseconds: 400), onTimeout: () => null);

  // —— Stage B: splash/UI bilan parallel (Firestore network) ——
  unawaited(PassengerCancelRulesHolder.load());

  final analyticsRepo = AnalyticsRepository();
  final reportService = DailyReportService(analyticsRepo);
  unawaited(reportService.ensureToday());

  final userId = prefs.getString('userId') ?? '';
  runApp(MyApp(
    isReturningUser: isReturningUser,
    languageSelected: languageSelected,
    hasFirebaseAuth: hasFirebaseAuth,
    isAnonymousAuth: isAnonymousAuth,
    userId: userId,
    analyticsRepo: analyticsRepo,
    reportService: reportService,
    deferRoleSync: onboarding,
    initialLocale: initialLocale,
    splashLaunch: splashLaunch,
  ));
}

/// Splash tugagach: FCM / GPS / notification / role sync.
Future<void> _deferredMobileBootstrap({
  required bool deferRoleSync,
  required bool isAnonymousAuth,
}) async {
  // Minimal versiya darvozasi — tarmoqdan yangilash. Splash tugagach,
  // chunki bu birinchi frame'ni kutdirmasligi kerak. Xato bo'lsa kesh
  // saqlanadi va ilova baribir ishlayveradi (qarang: AppVersionGate).
  unawaited(AppVersionGate.refresh());

  if (deferRoleSync) {
    try {
      await UserRoleSync().syncToPreferences();
    } catch (e, st) {
      debugPrint('UserRoleSync (deferred): $e\n$st');
    }
  }

  if (isAnonymousAuth) {
    // Qaytgan anonim (guest) foydalanuvchi — lastActiveAt yangilanadi;
    // hujjat allaqachon mavjud bo'lgani uchun signInAnonymously chaqirilmaydi.
    unawaited(AnonSessionService().ensureAnonymousSession());
  }

  if (kIsWeb) {
    // QR орқали кирилган компьютер: телефондан «Компьютерни тизимдан чиқариш» / жимлик → дарҳол
    // чиқиш, кейинги кириш — янги QR скан (эга 2026-11-28; жим тиклаш йўқ).
    QrWebSessionGuard.instance.onEnded = () {
      MyApp.navigatorKey.currentState?.pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const GuestIntroScreen()),
        (_) => false,
      );
    };
    unawaited(QrWebSessionGuard.instance.start());
    return;
  }

  try {
    await NotificationDelivery.ensureInitialized();
  } catch (e, st) {
    debugPrint('NotificationDelivery (deferred): $e\n$st');
  }

  try {
    await NotificationService.instance.setup();
  } catch (e, st) {
    debugPrint('NotificationService.setup (deferred): $e\n$st');
  }

  // navigatorKey tayyor — cold-start push navigation ishlaydi.
  try {
    await FCMService().init();
    await FCMService().startListeners();
  } catch (e, st) {
    debugPrint('FCM init (deferred): $e\n$st');
  }

  unawaited(DeviceTransferInboxService.instance.checkOnce());

  if (defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS) {
    try {
      await BackgroundGpsService.init();
    } catch (e, st) {
      debugPrint('BackgroundGpsService.init (deferred): $e\n$st');
    }
  }
}

Widget _homeFor(HomeScreenKind kind) {
  switch (kind) {
    case HomeScreenKind.languageSelect:
      return const LanguageSelectScreen();
    case HomeScreenKind.guestIntro:
      return const GuestIntroScreen();
    case HomeScreenKind.authRestore:
      return const AuthRestoreScreen();
    case HomeScreenKind.home:
      // AI пуфакча фақат бош саҳифа илдизда бўлганда (онбординг, кириш — йўқ; эга 2026-12-13).
      return const ZoneGate(child: AvaBubbleScope(root: true, module: AvaBubbleModules.home, child: HomeScreen()));
  }
}

class MyApp extends StatefulWidget {
  const MyApp({
    super.key,
    required this.isReturningUser,
    required this.languageSelected,
    required this.hasFirebaseAuth,
    required this.isAnonymousAuth,
    required this.userId,
    required this.analyticsRepo,
    required this.reportService,
    this.deferRoleSync = false,
    this.initialLocale,
    this.splashLaunch,
  });

  /// `main()` da prefs'dan sinxron hisoblangan til (LocaleNotifier boshlang'ich qiymati).
  final Locale? initialLocale;

  /// Кешдаги splash реклама креативи (`null` — сукут матни).
  final SplashAdLaunch? splashLaunch;

  final bool isReturningUser;
  final bool languageSelected;
  final bool hasFirebaseAuth;
  final bool isAnonymousAuth;
  final String userId;
  final AnalyticsRepository analyticsRepo;
  final DailyReportService reportService;

  /// Onboarding tugagan bo'lsa — Firestore role sync splash'dan keyin.
  final bool deferRoleSync;

  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  bool _deferredBootstrapped = false;

  /// Илова уйи биринчи марта чизилди — пуллик реклама бўлмаса splash шу пайт ёпилади (эга 2026-12-13, «а»).
  final _splashReady = ValueNotifier<bool>(false);

  /// Splash тили (build'да аниқланади) — кейинги очилиш креативи шу тилда тайёрланади (тил бўйича расм).
  String _splashLang = 'uz_Cyrl';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // FCM/notification/GPS — splash tugagach (ruxsat dialog splash ustida chiqmasin).
  }

  void _onSplashFinished() {
    if (_deferredBootstrapped) return;
    _deferredBootstrapped = true;
    unawaited(_deferredMobileBootstrap(
      deferRoleSync: widget.deferRoleSync,
      isAnonymousAuth: widget.isAnonymousAuth,
    ));
    // Сессияда БИР марта: кечаги кўрсатишлар йиғмаси серверга + кейинги очилиш креативи кешга.
    unawaited(SplashAdPrefetcher()
        .run(districtId: GeoContext.active.districtId, regionId: GeoContext.active.regionId, lang: _splashLang));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _splashReady.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(AppVersionGate.refresh());
      unawaited(ServiceConfigHolder.bootstrap());
      unawaited(DeferredSettlementQueue.flush());
      unawaited(DatingYouthPromoService.maybeShowOnAppOpen());
      // «Бу сизми?» — ilova fonda turgan paytda kelgan qurilma so'rovi.
      unawaited(DeviceTransferInboxService.instance.checkOnce());
    }
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (_) =>
              LocaleNotifier(initialLocale: widget.initialLocale)..init(),
        ),
        Provider<UserRepository>(create: (_) => UserRepository()),
        Provider<OrdersRepository>(create: (_) => OrdersRepository()),
        Provider<InventoryRepository>(create: (_) => InventoryRepository()),
        Provider<NewsRepository>(create: (_) => NewsRepository()),
        Provider<HomeTickerRepository>(create: (_) => HomeTickerRepository()),
        Provider<SellOffersRepository>(create: (_) => SellOffersRepository()),
        Provider<BreadRepository>(create: (_) => BreadRepository()),
        Provider<CarpetWashOrdersRepository>(
            create: (_) => CarpetWashOrdersRepository()),
        Provider<AgroPickupOrdersRepository>(
            create: (_) => AgroPickupOrdersRepository()),
        Provider<JobsRepository>(create: (_) => JobsRepository()),
        Provider<TripsRepository>(create: (_) => TripsRepository()),
        Provider<DriverRepository>(create: (_) => DriverRepository()),
        Provider<ChatRepository>(create: (_) => ChatRepository()),
        Provider<RidesRepository>(create: (_) => RidesRepository()),
        Provider<SchedulesRepository>(create: (_) => SchedulesRepository()),
        Provider<QueueRepository>(create: (_) => QueueRepository()),
        Provider<MarshrutDriverRepository>(
            create: (_) => MarshrutDriverRepository()),
        Provider<IntercityRidesRepository>(
            create: (_) => IntercityRidesRepository()),
        Provider<IntercityBookingsRepository>(
            create: (_) => IntercityBookingsRepository()),
        Provider<EntertainmentRepository>(
            create: (_) => EntertainmentRepository()),
        Provider<DeliveryRoutesRepository>(
            create: (_) => DeliveryRoutesRepository()),
        Provider<CollectionTasksRepository>(
            create: (_) => CollectionTasksRepository()),
        // Курьернинг жонли ҳолати — фақат `provider_presence` (D-CLEAN-1).
        Provider<ProviderPresenceRepository>(
            create: (_) => ProviderPresenceRepository()),
        Provider<SettingsRepository>(create: (_) => SettingsRepository()),
        Provider<AdsStorageService>(create: (_) => AdsStorageService()),
        Provider<AdsRepository>(create: (_) => AdsRepository()),
        Provider<AnalyticsRepository>.value(value: widget.analyticsRepo),
        Provider<DailyReportService>.value(value: widget.reportService),
        Provider<LocationService>(create: (_) => const LocationService()),
        Provider<AdminService>(create: (_) => AdminService()),
        Provider<EvStationRepository>(create: (_) => EvStationRepository()),
      ],
      child: Consumer<LocaleNotifier>(
        builder: (context, localeNotifier, _) {
          final splashLang = LocaleUtils.contentLangCode(
              localeNotifier.locale ?? widget.initialLocale ?? LocaleUtils.resolveFromDevice());
          _splashLang = splashLang;
          return AppLaunchSplash(
            onFinished: _onSplashFinished,
            launch: widget.splashLaunch,
            lang: splashLang,
            onShown: (ad) => unawaited(SplashAdCache.instance.recordImpression(ad.id, DateTime.now())),
            onAdvertise: () {
              final nav = MyApp.navigatorKey.currentState;
              // Эга 2026-12-01: банер босилса — шу жойнинг ўз экрани (тушунтириш + харид); бошқа жойлар —
              // «Бошқа реклама жойлари ›» орқали «Реклама бериш» марказида.
              if (nav != null) {
                unawaited(openSplashAdvertise(
                  nav,
                  lang: splashLang,
                  onOtherPlacements: () => unawaited(openAdCenter(nav, AdPlacementKind.splash)),
                ));
              }
            },
            onOpenAd: (ad) => unawaited(openSplashAdLink(ad)),
            ready: _splashReady,
            child: MaterialApp(
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            locale: localeNotifier.locale,
            supportedLocales: LocaleUtils.supportedAppLocales,
            localeResolutionCallback: LocaleUtils.localeResolutionCallback,
            navigatorKey: MyApp.navigatorKey,
            navigatorObservers: [appRouteObserver, AvaBubbleController.instance.tracker],
            // AI пуфакча (эга 2026-12-13) — бутун илова устида, бир марта; кўриниши админ модули `ai_bubble`.
            builder: (context, child) => AvaBubbleOverlay(
              navigator: () => MyApp.navigatorKey.currentState,
              child: child ?? const SizedBox.shrink(),
            ),
            debugShowCheckedModeBanner: false,
            title: 'AVA',
            theme: AppTheme.light,
            // Darvoza MaterialApp ICHIDA — `context.tr` uchun
            // AppLocalizations kerak. Odatda ko'rinmaydi: faqat
            // `minSupportedBuild` shu APK'dan yuqori bo'lsa ishlaydi.
            home: SplashReadySignal(
              ready: _splashReady,
              child: AppVersionGateView(
                child: _homeFor(resolveHomeScreenKind(
                  languageSelected: widget.languageSelected,
                  isReturningUser: widget.isReturningUser,
                  hasFirebaseAuth: widget.hasFirebaseAuth,
                  isAnonymousAuth: widget.isAnonymousAuth,
                )),
              ),
            ),
            ),
          );
        },
      ),
    );
  }
}
