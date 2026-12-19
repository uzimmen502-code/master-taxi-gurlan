// Бош саҳифа: бўлимлар кўринишга яқинлашганда юкланади, жонли тингловчилар кўринмаганда ёпилади
// (эга 2026-12-19 «розиман тузат», аудит A6 SP-1 / A2-02). Firestore'сиз — сохта оқимлар ва ҳисоблагичлар.
import 'dart:async';

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/features/ads/models/ad_model.dart';
import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/core/geo/module_geo_policy.dart';
import 'package:ava_gurlan/features/home/controllers/active_orders_controller.dart';
import 'package:ava_gurlan/features/home/home_strip_mix.dart' show HomeRealtyFeed;
import 'package:ava_gurlan/models/realty_listing.dart';
import 'package:ava_gurlan/features/home/widgets/home_ads_section.dart';
import 'package:ava_gurlan/features/home/widgets/home_lazy.dart';
import 'package:ava_gurlan/features/home/widgets/home_market_section.dart';
import 'package:ava_gurlan/models/active_trip.dart';
import 'package:ava_gurlan/models/intercity_booking.dart';
import 'package:ava_gurlan/models/job_ad.dart';
import 'package:ava_gurlan/models/order_model.dart';
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:ava_gurlan/repositories/intercity_bookings_repository.dart';
import 'package:ava_gurlan/repositories/rides_repository.dart';
import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Сўров бошланганини санайдиган бўлим.
class _Probe extends StatefulWidget {
  const _Probe({super.key, required this.onStart});

  final VoidCallback onStart;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with HomeLazyStartMixin<_Probe> {
  @override
  void onHomeNear() => widget.onStart();

  @override
  Widget build(BuildContext context) => const SizedBox(height: 200, child: Placeholder());
}

/// Бош саҳифа каби: скролл + [HomeLazyScope] + хабар тингловчиси. [above] — бўлим тепасидаги жой баландлиги.
class _LazyHost extends StatefulWidget {
  const _LazyHost({required this.child, required this.above, this.controller});

  final Widget child;
  final ValueNotifier<double> above;
  final ScrollController? controller;

  @override
  State<_LazyHost> createState() => _LazyHostState();
}

class _LazyHostState extends State<_LazyHost> {
  final _recheck = HomeLazyRecheck();

  @override
  void dispose() {
    _recheck.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        home: Scaffold(
          body: NotificationListener<Notification>(
            onNotification: _recheck.onNotification,
            child: HomeLazyScope(
              recheck: _recheck,
              child: CustomScrollView(
                controller: widget.controller,
                slivers: [
                  SliverList(
                    delegate: SliverChildListDelegate([
                      Column(children: [
                        ValueListenableBuilder<double>(
                          valueListenable: widget.above,
                          builder: (_, h, __) => SizedBox(height: h),
                        ),
                        widget.child,
                        const SizedBox(height: 3000),
                      ]),
                    ]),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

class _FakeRides implements RidesRepository {
  final local = StreamController<List<ActiveTrip>>.broadcast();
  final marshrut = StreamController<List<ActiveTrip>>.broadcast();
  int localOpens = 0;

  @override
  Stream<List<ActiveTrip>> watchActiveLocalTripsForUser(String userPhone) {
    localOpens++;
    return local.stream;
  }

  @override
  Stream<List<ActiveTrip>> watchActiveMarshrutTripsForUser(String userPhone) => marshrut.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

class _FakeIntercity implements IntercityBookingsRepository {
  final c = StreamController<List<IntercityBooking>>.broadcast();

  @override
  Stream<List<IntercityBooking>> watchByUser(String userPhone, {int limit = 10}) => c.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

AdModel _ad(String id, String title) => AdModel(id: id, ownerId: 'o', title: title, titleLower: title.toLowerCase(), description: '', price: 1000, phone: '', sellerName: '', imageUrls: const [], status: 'active', views: 0);

void main() {
  group('homeLazyNear (соф)', () {
    test('сукут: ярим экран олдиндан; экран ичида — яқин; ундан пастда ёки тепада — йўқ', () {
      expect(kHomeLazyPrefetchScreens, 0.5);
      expect(homeLazyNear(top: 100, height: 50, screenHeight: 600), isTrue);
      expect(homeLazyNear(top: 899, height: 50, screenHeight: 600), isTrue, reason: 'ярим экран олдиндан');
      expect(homeLazyNear(top: 900, height: 50, screenHeight: 600), isFalse, reason: 'чегарада — ҳали эмас');
      expect(homeLazyNear(top: 1199, height: 50, screenHeight: 600, prefetchScreens: 1), isTrue, reason: '1 экран олдиндан');
      expect(homeLazyNear(top: 5000, height: 50, screenHeight: 600), isFalse);
      expect(homeLazyNear(top: -340, height: 50, screenHeight: 600), isTrue, reason: 'тепада, пастки чети −290');
      expect(homeLazyNear(top: -400, height: 50, screenHeight: 600), isFalse, reason: 'бутунлай ярим экрандан тепада');
      expect(homeLazyNear(top: 700, height: 50, screenHeight: 600, prefetchScreens: 0), isFalse, reason: 'олдиндан 0');
    });
  });

  group('HomeLazyStartMixin', () {
    testWidgets('скоупсиз (тест, бошқа экран) — дарҳол, бир марта', (tester) async {
      var starts = 0;
      await tester.pumpWidget(MaterialApp(home: _Probe(onStart: () => starts++)));
      expect(starts, 1);
      await tester.pumpWidget(MaterialApp(home: _Probe(onStart: () => starts++)));
      await tester.pump();
      expect(starts, 1, reason: 'қайта қуриш — такрор сўров йўқ');
    });

    testWidgets('экрандан пастда — сўров йўқ; скролл яқинлашганда — бир марта; қайтиб скролл — такрор йўқ',
        (tester) async {
      tester.view.physicalSize = const Size(400, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var starts = 0;
      final above = ValueNotifier<double>(2000);
      final scroll = ScrollController();
      await tester.pumpWidget(_LazyHost(above: above, controller: scroll, child: _Probe(onStart: () => starts++)));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(starts, 0, reason: 'бўлим 2000 px да, экран 600 + олдиндан 300');

      scroll.jumpTo(500); // бўлим тепаси экранда 1500 — ҳали узоқ
      await tester.pump();
      expect(starts, 0);

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -700)); // тепаси ≈ 800 < 900
      await tester.pump();
      expect(starts, 1);

      scroll.jumpTo(0);
      await tester.pump();
      scroll.jumpTo(1800);
      await tester.pump();
      expect(starts, 1, reason: 'бир марта');
    });

    testWidgets('скроллсиз ўлчам ўзгариши (тепадаги бўлим кичрайди) — ҳам бошланади', (tester) async {
      tester.view.physicalSize = const Size(400, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var starts = 0;
      final above = ValueNotifier<double>(2000);
      await tester.pumpWidget(_LazyHost(above: above, child: _Probe(onStart: () => starts++)));
      await tester.pump();
      expect(starts, 0);
      above.value = 300; // масалан, бўш бўлим йиғилди
      await tester.pump();
      await tester.pump();
      expect(starts, 1);
    });

    testWidgets('тур (forceAll): узоқдаги бўлим ҳам дарҳол; endForce — кейинги янги бўлим яна кутади', (tester) async {
      tester.view.physicalSize = const Size(400, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var starts = 0;
      final recheck = HomeLazyRecheck();
      Widget host(Widget child) => MaterialApp(
            home: HomeLazyScope(
              recheck: recheck,
              child: SingleChildScrollView(child: Column(children: [const SizedBox(height: 4000), child])),
            ),
          );
      await tester.pumpWidget(host(_Probe(key: const ValueKey(1), onStart: () => starts++)));
      await tester.pump();
      expect(starts, 0);
      recheck.forceAll();
      await tester.pump();
      expect(starts, 1, reason: 'тур — жойлар силжимасин');
      recheck.endForce();
      await tester.pumpWidget(host(_Probe(key: const ValueKey(2), onStart: () => starts++)));
      await tester.pump();
      expect(starts, 1, reason: 'турдан кейин янги бўлим — яна дангаса');
      recheck.dispose();
    });
    testWidgets('биринчи кадрда экранда турган бўлим — дарҳол (кадрдан кейин)', (tester) async {
      var starts = 0;
      await tester.pumpWidget(_LazyHost(above: ValueNotifier<double>(0), child: _Probe(onStart: () => starts++)));
      // Ўлчам биринчи кадрдан кейин маълум — шу кадрнинг охирида (post-frame) бошланади.
      await tester.pump();
      expect(starts, 1);
    });
  });

  group('ҳақиқий бўлимлар', () {
    // Репозиторийлар FirebaseFirestore.instanceни яратади (сўровсиз) — ядро сохтаси етарли.
    setUpAll(() async {
      setupFirebaseCoreMocks();
      await Firebase.initializeApp();
    });
    setUp(() => ServiceConfigHolder.setForTest(
          defaults: ServiceModuleConfig.allEnabled(['cheap_products_home', 'jobs', 'supermarket']),
        ));
    tearDown(ServiceConfigHolder.resetForTest);

    testWidgets('Аралаш (HomeMarketSection): пастда — `ads` сўрови йўқ; яқинлашганда — 1 та, бир марталик',
        (tester) async {
      tester.view.physicalSize = const Size(400, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var opens = 0;
      final ads = StreamController<List<AdModel>>.broadcast();
      final scroll = ScrollController();
      await tester.pumpWidget(_LazyHost(
        above: ValueNotifier<double>(2500),
        controller: scroll,
        child: HomeMarketSection(
          onOpenAll: () {},
          onOpenAd: (_, __) {},
          watchAds: (limit) {
            opens++;
            return ads.stream;
          },
        ),
      ));
      await tester.pump(const Duration(seconds: 1));
      expect(opens, 0, reason: 'экрандан пастда — Firestore сўрови бошланмайди');

      scroll.jumpTo(1300); // тепаси 1200 — ҳали узоқ (700 + 350)
      await tester.pump();
      expect(opens, 0);
      scroll.jumpTo(1600); // тепаси 900 < 1050
      await tester.pump();
      await tester.pump();
      expect(opens, 1);
      expect(ads.hasListener, isTrue);

      ads.add([_ad('a1', 'Олма')]);
      await tester.pump();
      await tester.pump(); // setState жавоби кейинги кадрда
      expect(ads.hasListener, isFalse, reason: 'бир марталик: биринчи жавобдан кейин тингловчи ёпилди (views тарқалмайди)');
      expect(find.text('Олма', skipOffstage: false), findsOneWidget);

      // Кейинги ўзгариш (масалан, `views` ўсди) — бош саҳифа олмайди.
      ads.add([_ad('a1', 'Олма 2')]);
      await tester.pump();
      await tester.pump();
      expect(find.text('Олма 2', skipOffstage: false), findsNothing);
      expect(opens, 1);
    });

    testWidgets('«Янги эълонлар» (HomeAdsSection): скоупсиз — дарҳол; `ads` тингловчиси биринчи жавобдан кейин ёпилади',
        (tester) async {
      final jobs = StreamController<List<JobAd>>.broadcast();
      var opens = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: HomeAdsSection(
              adType: 'ad',
              titleKey: 'home_section_ads',
              onOpenAll: () {},
              onOpenAd: (_) {},
              watchJobs: () {
                opens++;
                return jobs.stream;
              },
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(opens, 1);
      expect(jobs.hasListener, isTrue);
      jobs.add(const <JobAd>[]);
      await tester.pump();
      expect(jobs.hasListener, isFalse);
    });
  });

  group('HomeRealtyFeed (иккала тасма — битта уй-жой сўрови)', () {
    tearDown(() {
      HomeRealtyFeed.debugLoader = null;
      HomeRealtyFeed.invalidate();
    });

    test('2 дақиқа ичида — битта сўров; бошқа доира/лимит — алоҳида; invalidate — қайта; хато — кешланмайди', () async {
      var calls = 0;
      var fail = false;
      HomeRealtyFeed.debugLoader = (scope, limit) async {
        calls++;
        if (fail) throw StateError('x');
        return const <RealtyListing>[];
      };
      const a = GeoScope(level: GeoLevel.district, area: GeoArea(regionId: 'xorazm', districtId: 'gurlan'));
      const b = GeoScope(level: GeoLevel.region, area: GeoArea(regionId: 'xorazm', districtId: 'gurlan'));
      await HomeRealtyFeed.scoped(a, limit: 10);
      await HomeRealtyFeed.scoped(a, limit: 10);
      expect(calls, 1, reason: 'Аралаш + «Янги эълонлар» — битта ўқиш');
      await HomeRealtyFeed.scoped(b, limit: 10);
      await HomeRealtyFeed.scoped(a, limit: 20);
      expect(calls, 3);
      HomeRealtyFeed.invalidate();
      await HomeRealtyFeed.scoped(a, limit: 10);
      expect(calls, 4, reason: 'тортиб янгилаш — серверга');
      HomeRealtyFeed.invalidate();
      fail = true;
      await expectLater(HomeRealtyFeed.scoped(a, limit: 10), throwsStateError);
      await Future<void>.delayed(Duration.zero);
      fail = false;
      await HomeRealtyFeed.scoped(a, limit: 10);
      expect(calls, 6, reason: 'хатодан кейин қайта сўралади');
    });
  });
  group('homeLiveStream', () {
    test('кўринмаганда манба ёпилади, кўрингач БИР марта қайта очилади; икки тингловчи — битта манба', () async {
      final live = ValueNotifier<bool>(true);
      var opens = 0;
      final src = StreamController<int>.broadcast();
      final s = homeLiveStream(() {
        opens++;
        return src.stream;
      }, live);
      final got = <int>[];
      final a = s.listen(got.add);
      final b = s.listen((_) {});
      await Future<void>.delayed(Duration.zero);
      expect(opens, 1, reason: 'икки тингловчи — битта Firestore тингловчиси');
      src.add(1);
      await Future<void>.delayed(Duration.zero);
      expect(got, [1]);

      live.value = false;
      await Future<void>.delayed(Duration.zero);
      expect(src.hasListener, isFalse, reason: 'ёпилди');
      live.value = false;
      live.value = true;
      await Future<void>.delayed(Duration.zero);
      expect(opens, 2, reason: 'бир марта қайта уланди');
      live.value = true;
      expect(opens, 2, reason: 'такрор очилмайди');

      await a.cancel();
      await b.cancel();
      await Future<void>.delayed(Duration.zero);
      expect(src.hasListener, isFalse, reason: 'тингловчи қолмади — манба ёпилди');
      live.value = false;
      live.value = true;
      expect(opens, 2, reason: 'тингловчисиз қайта очилмайди');
      await src.close();
    });

    testWidgets('StreamBuilder қайта қурилса — қайта обуна йўқ', (tester) async {
      final live = ValueNotifier<bool>(true);
      var opens = 0;
      final src = StreamController<int>.broadcast();
      final s = homeLiveStream(() {
        opens++;
        return src.stream;
      }, live);
      Widget app(int n) => Directionality(
            textDirection: TextDirection.ltr,
            child: StreamBuilder<int>(stream: s, builder: (_, snap) => Text('${snap.data}-$n')),
          );
      await tester.pumpWidget(app(1));
      await tester.pumpWidget(app(2));
      await tester.pumpWidget(app(3));
      expect(opens, 1);
      src.add(7);
      await tester.pump();
      await tester.pump(); // setState жавоби кейинги кадрда
      expect(find.text('7-3'), findsOneWidget);
      live.value = false;
      await tester.pump();
      expect(find.text('7-3'), findsOneWidget, reason: 'охирги қиймат қолади');
      await src.close();
    });
  });

  group('HomeLiveProbe', () {
    Widget host(ValueNotifier<bool> live, bool ticker) => MaterialApp(
          home: TickerMode(
            enabled: ticker,
            child: HomeLiveProbe(live: live, grace: const Duration(seconds: 30), child: const SizedBox()),
          ),
        );

    testWidgets('бошқа таб/саҳифа (TickerMode ўчиқ): 30 с дан кейин false; қайтса — дарҳол true', (tester) async {
      final live = ValueNotifier<bool>(true);
      await tester.pumpWidget(host(live, true));
      await tester.pump();
      expect(live.value, isTrue);

      await tester.pumpWidget(host(live, false));
      await tester.pump(const Duration(seconds: 29));
      expect(live.value, isTrue, reason: 'тез қайтишда тингловчилар узилмасин');
      await tester.pump(const Duration(seconds: 2));
      expect(live.value, isFalse);

      await tester.pumpWidget(host(live, true));
      await tester.pump();
      expect(live.value, isTrue);
    });

    testWidgets('қисқа чиқиш (10 с) — false бўлмайди', (tester) async {
      final live = ValueNotifier<bool>(true);
      var flips = 0;
      live.addListener(() => flips++);
      await tester.pumpWidget(host(live, true));
      await tester.pumpWidget(host(live, false));
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpWidget(host(live, true));
      await tester.pump(const Duration(seconds: 60));
      expect(live.value, isTrue);
      expect(flips, 0);
    });

    testWidgets('илова фонда (paused): 30 с дан кейин false; resumed — true', (tester) async {
      final live = ValueNotifier<bool>(true);
      await tester.pumpWidget(host(live, true));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 31));
      expect(live.value, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(live.value, isTrue);
    });
  });

  group('ActiveOrdersController.setLive', () {
    test('false — 4 обуна ёпилади, охирги ҳолат қолади; true — бир марта қайта уланади', () async {
      final rides = _FakeRides();
      final intercity = _FakeIntercity();
      final restaurant = StreamController<List<OrderModel>>.broadcast();
      final c = ActiveOrdersController(rides: rides, intercity: intercity, restaurantOrders: (_) => restaurant.stream);
      c.bind('998901234567');
      expect(c.activeSubscriptions, 4);
      expect(rides.localOpens, 1);
      expect(rides.local.hasListener, isTrue);

      c.setLive(false);
      expect(c.activeSubscriptions, 0);
      expect(rides.local.hasListener, isFalse);
      expect(intercity.c.hasListener, isFalse);
      expect(restaurant.hasListener, isFalse);

      c.bind('998901234567'); // қайта қуриш — ҳеч нарса
      expect(c.activeSubscriptions, 0);

      c.setLive(true);
      c.setLive(true);
      expect(c.activeSubscriptions, 4);
      expect(rides.localOpens, 2, reason: 'бир марта');
      c.dispose();
      await restaurant.close();
    });

    test('кўринмаганда телефон келса — обуна кўрингач', () {
      final rides = _FakeRides();
      final c = ActiveOrdersController(rides: rides, intercity: _FakeIntercity());
      c.setLive(false);
      c.bind('998901234567');
      expect(c.activeSubscriptions, 0);
      c.setLive(true);
      expect(c.activeSubscriptions, 3);
      c.dispose();
    });
  });
}
