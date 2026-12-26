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
import 'services/user_activity_ping.dart';
import 'services/background_gps_service.dart';
import 'services/location_service.dart';
import 'services/notification_delivery.dart';
import 'services/notification_service.dart';
import 'features/dating/services/dating_youth_promo_service.dart';
import 'core/app_check_bootstrap.dart';
import 'core/auth_ready.dart';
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
import 'features/home/controllers/home_controller.dart';
import 'features/supermarket/data/holiday_repository.dart' show HolidayCatalogCache;
import 'core/utils/formatters.dart';
import 'features/onboarding/screens/auth_restore_screen.dart';
import 'features/qr_login/services/qr_web_auth.dart';
import 'features/onboarding/screens/guest_start_screen.dart';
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
import 'features/invite_bonus/data/invite_link_cache.dart';
import 'features/invite_bonus/data/pending_invite_code.dart';
import 'features/my_shop/install_referrer_link.dart';
import 'features/my_shop/pending_shop_link.dart';
import 'features/relatives/data/pending_tree_invite.dart';
import 'features/relatives/services/relative_reminder_scheduler.dart';
import 'features/assistant/floating/ava_bubble_controller.dart'
    show AvaBubbleController, AvaBubbleModules, AvaBubbleScope;
import 'features/assistant/floating/ava_bubble_overlay.dart' show AvaBubbleOverlay;

/// Фаол туман модулларини сервердан ўқишни [_bootstrap] шунча кутади (аввал биринчи кадр уни ЧЕГАРАСИЗ кутарди —
/// `Source.server`, секин тармоқда сонияларча). Ошиб кетса — кешдаги ҳолат билан давом этади, жавоб келгач
/// `ServiceConfigHolder.revision` орқали янгиланади (бош экран `bootstrap()` ҳам янгилайди).
const _kGeoSyncBudget = Duration(seconds: 1);

void main() async {
  // `main()` бошидан ўтган вақт (logcat `[boot]` қаторлари — телефонда ўлчаш учун; двигатель ишга тушиши кирмайди).
  final bootClock = Stopwatch()..start();
  WidgetsFlutterBinding.ensureInitialized();
  // Дўкон ҳаволаси (`/?shop=<id>`) — бош саҳифа очилгач шу дўкон очилади (5-босқич, фақат веб).
  PendingShopLink.captureFromUrl();
  // Android App Links: `https://master-taxi-gurlan.web.app/s/<id>` иловани очса (cold start ҳам, ишлаб турганда
  // ҳам) — ўша навбатга тушади. Оқим бошланғич ҳаволани ҳам беради. Вебда чақирилмайди (веб — юқоридаги қатор).
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    // Шажара таклифи `/i/<token>` ҳам шу оқимдан (S2) — битта AppLinks, broadcast нусха иккала навбатга.
    final appLinks = AppLinks().uriLinkStream.asBroadcastStream();
    PendingShopLink.listenAppLinks(appLinks);
    PendingTreeInvite.listenAppLinks(appLinks);
    // «Таклиф бонуси» ҳаволаси `/r/<code>` (эга 2026-12-26) — шу оқимдан; фақат кодни қурилмада сақлайди.
    PendingInviteCode.listenAppLinks(appLinks);
  }
  // Firestore veb SDK "Unexpected state" bug'idan avto-tiklash (faqat web).
  installFirestoreCrashGuard();

  // —— Stage 0: БИРИНЧИ КАДР (splash) — фақат маҳаллий маълумот (prefs + битта файл), Firebase ва тармоқ
  // кутилмайди (эга 2026-12-14: «Илова юкланишидаги Splash экранни ҳам тез очилишини таъминла»). ——
  final prefs = await SharedPreferences.getInstance();
  // Til sinxron — splash va MaterialApp birinchi kadrdanoq to'g'ri tilda (null oyna yo'q).
  final initialLocale = LocaleUtils.effectiveLocaleFrom(prefs);
  // Тил файли (~650 КБ) — фон isolate'да ҳозирдан декод бўлади (кутилмайди): MaterialApp қурилганда кешда тайёр,
  // уй биринчи кадрданоқ тўғри тилда (тезлик аудити 2026-12-14 P0, эга 2026-12-15).
  AppLocalizations.preload(initialLocale);
  // Module gating — oxirgi kesh (яшаш жойи ҳам шу ерда); Firestore refresh Home post-frame'da.
  // Фаол ҳудуд ва модул танловлари (D-GEO-1) — фақат SharedPreferences; сервер ўқиши [_bootstrap]да (чегара билан).
  // Иккаласи бир-бирига боғлиқ эмас (фақат prefs) — параллел.
  await Future.wait<void>([ServiceConfigHolder.loadCacheOnly(), GeoContext.loadLocal()]);

  // —— Stage A: Firebase, App Check ва бошқалар — ҲОЗИР бошланади, splash экранда турган пайтда тугайди;
  // илованинг ўзи ([MyApp]) шундан кейин splash остида қурилади. Splash реклама кешини ўқиш (пастда) уни кутмайди
  // (аввал Firebase шу ўқишдан кейин бошланарди). ——
  final boot = _bootstrap(prefs);

  // Splash реклама (эга 2026-11-28): ФАҚАТ маҳаллий кеш (prefs + файл) — тармоқ кутилмайди.
  // Кейинги очилиш учун креатив splash тугагач олдиндан юкланади (`SplashAdPrefetcher`).
  final splashLaunch = await SplashAdCache.instance
      .loadForLaunch(now: DateTime.now(), districtId: GeoContext.active.districtId, regionId: GeoContext.active.regionId)
      .timeout(const Duration(milliseconds: 400), onTimeout: () => null);

  // Реклама расми биринчи кадрда чизилсин: декодлаш (фон оқимида, Stage A билан параллел) — кўпи билан
  // [AppLaunchSplash.warmUpBudget]; шу пайтда экранда native splash (ўша ранг) туради.
  final splashImage = splashLaunch?.imageBytes;
  if (splashImage != null) {
    await AppLaunchSplash.warmUpImage(splashImage)
        .timeout(AppLaunchSplash.warmUpBudget, onTimeout: () => false);
  }

  runApp(_AppLaunchRoot(
    boot: boot,
    splashLaunch: splashLaunch,
    initialLocale: initialLocale,
    clock: bootClock,
  ));
}

/// [_bootstrap] натижаси — [MyApp] параметрлари.
class _AppBoot {
  const _AppBoot({
    required this.isReturningUser,
    required this.languageSelected,
    required this.hasFirebaseAuth,
    required this.isAnonymousAuth,
    required this.userId,
    required this.analyticsRepo,
    required this.reportService,
    required this.deferRoleSync,
  });

  final bool isReturningUser;
  final bool languageSelected;
  final bool hasFirebaseAuth;
  final bool isAnonymousAuth;
  final String userId;
  final AnalyticsRepository analyticsRepo;
  final DailyReportService reportService;
  final bool deferRoleSync;
}

/// Stage A — splash экранда турган пайтда (биринчи кадрни кутдирмайди). Тартиб аввалгидек: App Check — Firebase'дан
/// кейин, бошқа Firebase чақирувларидан олдин; Firestore созламаси — биринчи Firestore ўқишидан олдин.
/// Хато бўлса [MyApp] қурилмайди (аввал ҳам `runApp` чақирилмасди) — splash туради, сабаби logcat'да.
Future<_AppBoot> _bootstrap(SharedPreferences prefs) async {
  try {
    // Фақат SharedPreferences/PackageInfo — Firebase'ни кутмайди, у билан параллел.
    final localCaches = Future.wait<void>([
      // Бош экран карточкалари (Супермаркет, саватча) — охирги маълум ҳолат, дарҳол кўрсатиш учун (эга 2026-11-30).
      HomeCardHints.load(),
      HolidayCatalogCache.restore(),
      // Minimal versiya darvozasi — kesh'dan (tarmoqsiz, tez). Tarmoq
      // yangilanishi splash tugagach (`_deferredMobileBootstrap`).
      AppVersionGate.loadCacheOnly(),
      // «Таклиф бонуси» ҳолати (профил қатори, бош саҳифа карточкаси) — охирги сервер жавоби, тармоқсиз (эга 2026-12-26).
      InviteLinkCache.load(),
    ]);

    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    // App Check (ega 2026-12-06): faqat Android; xato ishga tushishni to'xtatmaydi.
    await AppCheckBootstrap.activate();
    // Бош экран callable'лари Auth сессияси тиклангунча кутади (веб: IndexedDB; эга 2026-12-15) — кутмайди, фақат
    // биринчи authStateChanges ҳодисасини тинглайди.
    AuthReady.arm();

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

    final languageSelected = prefs.containsKey('saved_language');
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

    // Модул дарвозаси фаол туман бўйича — Firestore созламасидан кейин; сервер ўқиши кўпи билан [_kGeoSyncBudget].
    await GeoContext.syncActiveModules().timeout(_kGeoSyncBudget, onTimeout: () {});
    await localCaches;

    // —— Stage B: splash/UI bilan parallel (Firestore network) ——
    unawaited(PassengerCancelRulesHolder.load());

    final analyticsRepo = AnalyticsRepository();
    final reportService = DailyReportService(analyticsRepo);
    unawaited(reportService.ensureToday());

    return _AppBoot(
      isReturningUser: isReturningUser,
      languageSelected: languageSelected,
      hasFirebaseAuth: hasFirebaseAuth,
      isAnonymousAuth: isAnonymousAuth,
      userId: prefs.getString('userId') ?? '',
      analyticsRepo: analyticsRepo,
      reportService: reportService,
      deferRoleSync: onboarding,
    );
  } catch (e, st) {
    debugPrint('[boot] BOOT_FAILED: $e\n$st');
    rethrow;
  }
}

/// Илова илдизи (эга 2026-12-14): splash БИРИНЧИ кадрда (фақат маҳаллий кешдан), илованинг ўзи ([MyApp]) —
/// [boot] тугагач, splash остида қурилади. Splash [MyApp] уйи биринчи марта чизилмагунча ёпилмайди
/// ([SplashReadySignal]) — ярим қурилган илова кўринмайди.
class _AppLaunchRoot extends StatefulWidget {
  const _AppLaunchRoot({
    required this.boot,
    required this.splashLaunch,
    required this.initialLocale,
    required this.clock,
  });

  final Future<_AppBoot> boot;

  /// Кешдаги splash реклама креативи (`null` — сукут матни).
  final SplashAdLaunch? splashLaunch;

  /// `main()` да prefs'дан синхрон ҳисобланган тил.
  final Locale initialLocale;
  final Stopwatch clock;

  @override
  State<_AppLaunchRoot> createState() => _AppLaunchRootState();
}

class _AppLaunchRootState extends State<_AppLaunchRoot> {
  bool _deferredBootstrapped = false;

  /// Илова уйи биринчи марта чизилди — splash шундан кейингина ёпилади.
  final _splashReady = ValueNotifier<bool>(false);

  /// Splash тили — prefs'даги тил (аввалги `LocaleNotifier` бошланғич қиймати билан бир хил); кейинги очилиш
  /// креативи ҳам шу тилда тайёрланади (тил бўйича расм).
  late final String _splashLang = LocaleUtils.contentLangCode(widget.initialLocale);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _mark('splash first frame'));
    _splashReady.addListener(_onReady);
  }

  @override
  void dispose() {
    _splashReady.dispose();
    super.dispose();
  }

  void _mark(String what) => debugPrint('[boot] $what +${widget.clock.elapsedMilliseconds} ms');

  void _onReady() {
    if (_splashReady.value) _mark('app ready');
  }

  void _onSplashFinished() {
    if (_deferredBootstrapped) return;
    _deferredBootstrapped = true;
    _mark('splash closed');
    // FCM/notification/GPS — splash tugagach (ruxsat dialog splash ustida chiqmasin). Splash [MyApp] тайёр бўлмагунча
    // ёпилмайди, демак Firebase тайёр; `then` — ҳар эҳтимолга. Boot хатоси [_bootstrap]да ёзилган.
    unawaited(widget.boot.then<void>((b) {
      unawaited(_deferredMobileBootstrap(
        deferRoleSync: b.deferRoleSync,
        isAnonymousAuth: b.isAnonymousAuth,
      ));
      // Сессияда БИР марта: кечаги кўрсатишлар йиғмаси серверга + кейинги очилиш креативи кешга.
      unawaited(SplashAdPrefetcher()
          .run(districtId: GeoContext.active.districtId, regionId: GeoContext.active.regionId, lang: _splashLang));
    }, onError: (Object _) {}));
  }

  @override
  Widget build(BuildContext context) {
    final splashLang = _splashLang;
    return AppLaunchSplash(
      onFinished: _onSplashFinished,
      launch: widget.splashLaunch,
      lang: splashLang,
      onShown: (ad) {
        _mark('splash ad shown');
        unawaited(SplashAdCache.instance.recordImpression(ad.id, DateTime.now()));
      },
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
      // Илова Firebase тайёр бўлгач қурилади; ungacha splash остида бўш (кўринмайди).
      child: FutureBuilder<_AppBoot>(
        future: widget.boot,
        builder: (context, snap) {
          final b = snap.data;
          if (b == null) return const SizedBox.shrink();
          return MyApp(
            isReturningUser: b.isReturningUser,
            languageSelected: b.languageSelected,
            hasFirebaseAuth: b.hasFirebaseAuth,
            isAnonymousAuth: b.isAnonymousAuth,
            userId: b.userId,
            analyticsRepo: b.analyticsRepo,
            reportService: b.reportService,
            deferRoleSync: b.deferRoleSync,
            initialLocale: widget.initialLocale,
            splashReady: _splashReady,
          );
        },
      ),
    );
  }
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

  // V1 (эга 2026-12-20): бош экран ([HomeController]) ролни splash остида аллақачон синхронлаган бўлса — такрорий
  // `users/{id}` ўқиши йўқ. Бош экран ҳали йўқ (кириш тиклаш, ҳудуд танлаш) — аввалгидек шу ерда.
  if (HomeController.needsDeferredRoleSync(deferRoleSync)) {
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
        MaterialPageRoute<void>(builder: (_) => const GuestStartScreen()),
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
  // Эски «Саналар» маҳаллий эслатмалари (S2'да олиб ташланди) — қурилмада қолганлари бир марта бекор қилинади.
  unawaited(RelativeReminderScheduler.cancelLegacy());

  // navigatorKey tayyor — cold-start push navigation ishlaydi.
  try {
    await FCMService().init();
    await FCMService().startListeners();
  } catch (e, st) {
    debugPrint('FCM init (deferred): $e\n$st');
  }
  // «Илова пульси» (эга 2026-12-25): кунига бир марта users.lastActiveAt — кутилмайди, хато ютилади.
  unawaited(UserActivityPing.pingIfNeeded());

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
    case HomeScreenKind.guestStart:
      return const GuestStartScreen();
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
    required this.splashReady,
  });

  /// `main()` da prefs'dan sinxron hisoblangan til (LocaleNotifier boshlang'ich qiymati).
  final Locale? initialLocale;

  /// Уй биринчи марта чизилгач `true` ([SplashReadySignal]) — splash ([_AppLaunchRoot]) шундан кейин ёпилади.
  final ValueNotifier<bool> splashReady;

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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // FCM/notification/GPS — splash tugagach ([_AppLaunchRoot]; ruxsat dialog splash ustida chiqmasin).
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(AppVersionGate.refresh());
      unawaited(ServiceConfigHolder.bootstrap());
      unawaited(DeferredSettlementQueue.flush());
      unawaited(DatingYouthPromoService.maybeShowOnAppOpen());
      unawaited(UserActivityPing.pingIfNeeded()); // янги Тошкент кунига қайтилса — 1 ёзув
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
      // Splash ([AppLaunchSplash]) энди илдизда ([_AppLaunchRoot]) — бу ерда фақат илованинг ўзи.
      child: Consumer<LocaleNotifier>(
        builder: (context, localeNotifier, _) {
          return MaterialApp(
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
              ready: widget.splashReady,
              child: AppVersionGateView(
                child: _homeFor(resolveHomeScreenKind(
                  languageSelected: widget.languageSelected,
                  isReturningUser: widget.isReturningUser,
                  hasFirebaseAuth: widget.hasFirebaseAuth,
                  isAnonymousAuth: widget.isAnonymousAuth,
                )),
              ),
            ),
          );
        },
      ),
    );
  }
}
