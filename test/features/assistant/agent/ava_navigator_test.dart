// AVA AI навигатори (шартнома v1 §3, эга 2026-12-15): 42 нишон, параметр текшируви, модул дарвозаси,
// телефон, «ҳеч нарса яратмайди» (SearchingScreen фақат мавжуд сафар id си билан, кутиш экрани йўқ).
import 'dart:io';

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/features/ads/screens/cheap_products_screen.dart';
import 'package:ava_gurlan/features/agro_pickup/screens/milk_pickup_screen.dart';
import 'package:ava_gurlan/features/assistant/agent/ava_ai_contract.dart';
import 'package:ava_gurlan/features/assistant/agent/ava_navigator.dart';
import 'package:ava_gurlan/features/assistant/screens/price_search_screen.dart';
import 'package:ava_gurlan/features/bread/screens/bread_screen.dart';
import 'package:ava_gurlan/features/business_orders/screens/business_order_screen.dart';
import 'package:ava_gurlan/features/car_insurance/screens/car_insurance_screen.dart';
import 'package:ava_gurlan/features/carpet_wash/screens/carpet_wash_screen.dart';
import 'package:ava_gurlan/features/demand_offer/domain/demand_enums.dart';
import 'package:ava_gurlan/features/demand_offer/presentation/demand_composer/demand_composer_screen.dart';
import 'package:ava_gurlan/features/demand_offer/ui_adapters/demand_ui_adapter.dart';
import 'package:ava_gurlan/features/ev_charging/screens/ev_charging_map_screen.dart';
import 'package:ava_gurlan/features/intercity_taxi/passenger/screens/intercity_taxi_screen.dart';
import 'package:ava_gurlan/features/jobs/screens/jobs_screen.dart';
import 'package:ava_gurlan/features/local_taxi/passenger/screens/local_taxi_active_trip_screen.dart';
import 'package:ava_gurlan/features/local_taxi/passenger/screens/local_taxi_screen.dart';
import 'package:ava_gurlan/features/local_taxi/passenger/screens/searching_screen.dart';
import 'package:ava_gurlan/features/logistics/screens/logistics_home_screen.dart';
import 'package:ava_gurlan/features/logistics/screens/logistics_order_screen.dart';
import 'package:ava_gurlan/features/marshrut/passenger/screens/marshrut_taxi_screen.dart';
import 'package:ava_gurlan/features/marshrut/passenger/screens/marshrut_waiting_screen.dart';
import 'package:ava_gurlan/features/oil_change/screens/oil_change_home_screen.dart';
import 'package:ava_gurlan/features/profile/screens/news_hub_screen.dart';
import 'package:ava_gurlan/features/profile/screens/order_news_detail_screen.dart';
import 'package:ava_gurlan/features/profile/screens/wallet_screen.dart';
import 'package:ava_gurlan/features/realty/screens/my_realty_listings_screen.dart';
import 'package:ava_gurlan/features/realty/screens/realty_detail_screen.dart';
import 'package:ava_gurlan/features/realty/screens/realty_screen.dart';
import 'package:ava_gurlan/features/relatives/screens/relatives_screen.dart';
import 'package:ava_gurlan/features/restaurants/domain/restaurant_models.dart';
import 'package:ava_gurlan/features/restaurants/screens/courier_tracking_screen.dart';
import 'package:ava_gurlan/features/restaurants/screens/restaurant_order_screen.dart';
import 'package:ava_gurlan/features/restaurants/screens/restaurant_screen.dart';
import 'package:ava_gurlan/features/restaurants/screens/restaurants_list_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_basket_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_food_city_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/sm_group_entry_screen.dart';
import 'package:ava_gurlan/features/supermarket/screens/supermarket_home_screen.dart';
import 'package:ava_gurlan/features/tutors/screens/tutor_list_screen.dart';
import 'package:ava_gurlan/features/tutors/screens/tutor_subjects_screen.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_shop.dart';
import 'package:ava_gurlan/features/tv_market/screens/tv_shop_item_detail_screen.dart';
import 'package:ava_gurlan/features/tv_market/services/shop_stats_recorder.dart';
import 'package:ava_gurlan/features/vacancies/screens/vacancies_screen.dart';
import 'package:ava_gurlan/features/wholesale/screens/wholesale_market_screen.dart';
import 'package:ava_gurlan/features/wholesale/screens/wholesale_order_detail_screen.dart';
import 'package:ava_gurlan/features/yuk_intercity/screens/yuk_intercity_screen.dart';
import 'package:ava_gurlan/features/yuk_local/screens/yuk_local_screen.dart';
import 'package:ava_gurlan/models/active_trip.dart';
import 'package:ava_gurlan/models/job_ad.dart';
import 'package:ava_gurlan/models/realty_listing.dart';
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:ava_gurlan/models/user_address.dart';
import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _phone = '998901234567';

class _Recorder extends NavigatorObserver {
  final pushed = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => pushed.add(route);
}

/// Фейклар чақирувлари.
class _Calls {
  int phonePrompts = 0;
  int profileOpens = 0;
  final blocked = <String>[];
  final messages = <String>[];
  final markets = <String>[];
}

class _Fakes {
  _Fakes({
    this.phone = _phone,
    this.restaurantsTester = false,
    this.logisticsTester = false,
    this.insurance = true,
    this.listing,
    this.item,
    this.trip,
    this.address,
    this.restaurant,
    this.intent,
    this.throwOnLoad = false,
    DateTime Function()? now,
  }) : now = now ?? DateTime.now;

  final String phone;
  final bool restaurantsTester;
  final bool logisticsTester;
  final bool insurance;
  final RealtyListing? listing;
  final TvShopItem? item;
  final ActiveTrip? trip;
  final UserAddress? address;
  final Restaurant? restaurant;
  final IntentResult? intent;
  final bool throwOnLoad;
  final DateTime Function() now;
  final calls = _Calls();

  Future<T?> _l<T>(T? v) async {
    if (throwOnLoad) throw StateError('permission-denied');
    return v;
  }

  AvaNavDeps deps() => AvaNavDeps(
        readPhone: () async => phone,
        restaurantsTester: () async => restaurantsTester,
        logisticsTester: () async => logisticsTester,
        carInsuranceAvailable: (_) async => insurance,
        loadRealtyListing: (_) => _l(listing),
        loadShopItem: (_) => _l(item),
        loadTrip: (_) => _l(trip),
        loadUserAddress: (_) => _l(address),
        detectIntent: (text) async => intent ?? IntentResult(rawText: text),
        loadRestaurant: (_) => _l(restaurant),
        openMarket: (ctx, marketId, {push, initialCategory = ''}) async {
          calls.markets.add('$marketId|$initialCategory');
          await push?.call(const Placeholder());
        },
        rootNavigator: () => null,
        promptPhone: (_) => calls.phonePrompts++,
        showBlocked: (_, module) => calls.blocked.add(module),
        showMessage: (_, key) => calls.messages.add(key),
        openProfile: (_) async => calls.profileOpens++,
        now: now,
      );
}

final _gpsAddress = UserAddress.fromMap(const {'lat': 41.5, 'lng': 60.6, 'street': 'x'});

_Fakes _allFound({String phone = _phone, ActiveTrip? trip}) => _Fakes(
      phone: phone,
      listing: RealtyListing.fromMap('l1', const {}),
      item: TvShopItem.fromMap('i1', const {'ownerPhone': '998900000000', 'title': 'Олма'}),
      trip: trip ?? const ActiveTrip(id: 't1', status: 'accepted', userPhone: _phone, taxiType: 'local'),
      address: _gpsAddress,
      restaurant: Restaurant.fromMap('r1', const {'name': 'Кафе', 'status': 'approved'}),
    );

/// Мажбурий (ва [withOptional] бўлса ихтиёрий) параметрлар учун намунавий тўғри қийматлар.
Map<String, dynamic> _sampleParams(AvaNavSpec spec, {bool withOptional = false}) {
  String sample(AvaParamKind k) => switch (k) {
        AvaParamKind.id => 'abc_123',
        AvaParamKind.text => 'Гурлан',
        AvaParamKind.query => 'олма',
        AvaParamKind.kind => 'service',
        AvaParamKind.subject => 'math',
      };
  return {
    for (final e in spec.required.entries) e.key: sample(e.value),
    if (withOptional)
      for (final e in spec.optional.entries) e.key: sample(e.value),
  };
}

const _expectedScreen = <String, Type>{
  'intercity.search': IntercityTaxiScreen,
  'local_taxi.home': LocalTaxiScreen,
  'marshrut.home': MarshrutTaxiScreen,
  'yuk_local.home': YukLocalScreen,
  'yuk_intercity.home': YukIntercityScreen,
  'supermarket.home': SupermarketHomeScreen,
  'supermarket.group': SmGroupEntryScreen,
  'supermarket.basket': SmBasketScreen,
  'food_city.home': SmFoodCityScreen,
  'holiday.basket': SmBasketScreen,
  'market.home': Placeholder,
  'wholesale.home': WholesaleMarketScreen,
  'restaurants.list': RestaurantsListScreen,
  'restaurant.page': RestaurantScreen,
  'realty.home': RealtyScreen,
  'realty.listing': RealtyDetailScreen,
  'realty.my': MyRealtyListingsScreen,
  'shop.item': TvShopItemDetailScreen,
  'jobs.home': JobsScreen,
  'vacancies.home': VacanciesScreen,
  'car_insurance.home': CarInsuranceScreen,
  'logistics.home': LogisticsHomeScreen,
  'logistics.order': LogisticsOrderScreen,
  'demand.composer': DemandComposerScreen,
  'tutors.home': TutorSubjectsScreen,
  'relatives.home': RelativesScreen,
  'ev.map': EvChargingMapScreen,
  'wallet.home': WalletScreen,
  'price_search.home': PriceSearchScreen,
  'aralash.home': CheapProductsScreen,
  'bread.home': BreadScreen,
  'carpet.home': CarpetWashScreen,
  'milk.home': MilkPickupScreen,
  'oil_change.home': OilChangeHomeScreen,
  'order.supermarket': OrderNewsDetailScreen,
  'order.restaurant': RestaurantOrderScreen,
  'order.wholesale': WholesaleOrderDetailScreen,
  'order.business': BusinessOrderScreen,
  'order.courier': CourierTrackingScreen,
  'order.intercity': IntercityTaxiScreen,
  'order.local_taxi': LocalTaxiActiveTripScreen,
  'orders.all': NewsHubScreen,
};

Widget _pageOf(Route<dynamic> r, BuildContext ctx) {
  if (r is MaterialPageRoute) return r.builder(ctx);
  if (r is PageRouteBuilder) {
    return r.pageBuilder(ctx, kAlwaysCompleteAnimation, kAlwaysCompleteAnimation);
  }
  throw StateError('unexpected route ${r.runtimeType}');
}

/// «Ҳеч нарса яратмайди» қоидаси: кутиш экрани йўқ, қидирув экрани фақат мавжуд сафар id си билан.
void _expectNotBlocked(Widget w) {
  expect(w, isNot(isA<MarshrutWaitingScreen>()));
  if (w is SearchingScreen) {
    expect(w.tripId, isNotNull);
    expect(w.tripId!.trim(), isNotEmpty);
  }
}

Future<({BuildContext ctx, _Recorder rec})> _host(WidgetTester tester) async {
  final rec = _Recorder();
  late BuildContext ctx;
  await tester.pumpWidget(MaterialApp(
    navigatorObservers: [rec],
    home: Scaffold(
      body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox.shrink();
      }),
    ),
  ));
  rec.pushed.clear();
  return (ctx: ctx, rec: rec);
}

void _allModulesOpen({Map<String, ModuleStatus> override = const {}}) {
  ServiceConfigHolder.setForTest(
    defaults: ServiceModuleConfig({
      for (final id in kKnownModuleIds) id: ModuleStatus.enabled,
      ...override,
    }),
    enforce: true,
  );
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
    ShopStatsRecorder.sink = (_) async {};
  });

  setUp(() => _allModulesOpen());
  tearDown(ServiceConfigHolder.resetForTest);

  group('шартнома', () {
    test('42 нишон — kAvaTargetIds билан айнан бир хил', () {
      expect(kAvaTargetIds.length, 42);
      expect(kAvaNavSpecs.keys.toSet(), kAvaTargetIds);
    });

    test('параметрлар/мажбурийлар — docs/ava_ai_contract_v1.md §3 жадвали билан бир хил', () {
      final doc = File('docs/ava_ai_contract_v1.md').readAsStringSync().replaceAll(r'\|', '/');
      final md = doc.substring(doc.indexOf('## 3.'), doc.indexOf('## 4.'));
      final row = RegExp(r'^\| `([a-z_.]+)` \| ([^|]*) \|', multiLine: true);
      final rows = {for (final m in row.allMatches(md)) m.group(1)!: m.group(2)!.trim()};
      expect(rows.keys.toSet(), kAvaTargetIds);
      for (final e in kAvaNavSpecs.entries) {
        final cell = rows[e.key]!;
        final all = <String>{};
        final req = <String>{};
        if (cell != '—') {
          for (final part in cell.split(',')) {
            final m = RegExp(r'^([A-Za-z]+)(\?)?').firstMatch(part.trim());
            if (m == null) continue;
            all.add(m.group(1)!);
            if (m.group(2) == null) req.add(m.group(1)!);
          }
        }
        expect({...e.value.required.keys, ...e.value.optional.keys}, all, reason: '${e.key} params');
        expect(e.value.required.keys.toSet(), req, reason: '${e.key} req');
      }
    });

    final serverContract = File('functions/ava_ai/contract.js');
    test('модул/параметр/мажбурийлар — functions/ava_ai/contract.js TARGETS билан бир хил', () {
      final src = serverContract.readAsStringSync();
      final re = RegExp(
        r"'([a-z_.]+)': \{ module: (null|'([a-z_]+)'), params: \[([^\]]*)\](?:, req: \[([^\]]*)\])? \}",
      );
      List<String> names(String? s) =>
          RegExp(r"'([A-Za-z]+)'").allMatches(s ?? '').map((m) => m.group(1)!).toList();
      final server = {for (final m in re.allMatches(src)) m.group(1)!: m};
      expect(server.keys.toSet(), kAvaTargetIds);
      for (final e in kAvaNavSpecs.entries) {
        final m = server[e.key]!;
        expect(e.value.module, m.group(3), reason: '${e.key} module');
        expect(
          {...e.value.required.keys, ...e.value.optional.keys},
          names(m.group(4)).toSet(),
          reason: '${e.key} params',
        );
        expect(e.value.required.keys.toSet(), names(m.group(5)).toSet(), reason: '${e.key} req');
      }
    },
        // Илова шохида сервер нусхаси йўқ — сервер шохи билан бирлашгач ишлайди.
        skip: serverContract.existsSync() ? false : 'functions/ava_ai/contract.js бу дарахтда йўқ');
  });

  group('ҳар бир нишон очилади (фейклар)', () {
    for (final id in kAvaTargetIds) {
      for (final withOptional in [false, true]) {
        testWidgets('$id${withOptional ? ' (+ихтиёрий)' : ''}', (tester) async {
          final h = await _host(tester);
          final f = _allFound();
          final nav = AvaNavigator(deps: f.deps());
          final target = AvaTarget(id, _sampleParams(kAvaNavSpecs[id]!, withOptional: withOptional));
          expect(nav.canHandle(target), isTrue);
          expect(await nav.open(h.ctx, target), isTrue, reason: '${f.calls.messages} ${f.calls.blocked}');
          expect(h.rec.pushed, hasLength(1));
          final page = _pageOf(h.rec.pushed.single, h.ctx);
          final expected = id == 'tutors.home' && withOptional ? TutorListScreen : _expectedScreen[id];
          expect(page.runtimeType, expected);
          _expectNotBlocked(page);
          expect(f.calls.blocked, isEmpty);
          expect(f.calls.phonePrompts, 0);
        });
      }
    }
  });

  group('параметрлар', () {
    testWidgets('мажбурийси йўқ ёки шакли нотўғри — false, экран очилмайди', (tester) async {
      final h = await _host(tester);
      final f = _allFound();
      for (final e in kAvaNavSpecs.entries.where((e) => e.value.required.isNotEmpty)) {
        final nav = AvaNavigator(deps: f.deps());
        final missing = AvaTarget(e.key);
        expect(nav.canHandle(missing), isFalse, reason: e.key);
        expect(await nav.open(h.ctx, missing), isFalse, reason: e.key);
        final bad = AvaTarget(e.key, {for (final k in e.value.required.keys) k: 'a/b c'});
        expect(nav.canHandle(bad), isFalse, reason: e.key);
        expect(await nav.open(h.ctx, bad), isFalse, reason: e.key);
        final empty = AvaTarget(e.key, {for (final k in e.value.required.keys) k: '  '});
        expect(nav.canHandle(empty), isFalse, reason: e.key);
      }
      expect(h.rec.pushed, isEmpty);
    });

    testWidgets('ихтиёрий параметр нотўғри — false; номаълум калит эътиборсиз', (tester) async {
      final h = await _host(tester);
      final nav = AvaNavigator(deps: _allFound().deps());
      expect(nav.canHandle(const AvaTarget('jobs.home', {'kind': 'cooking'})), isFalse);
      expect(nav.canHandle(const AvaTarget('tutors.home', {'subject': 'cooking'})), isFalse);
      expect(nav.canHandle(AvaTarget('yuk_local.home', {'listingId': 'x' * 129})), isFalse);
      expect(nav.canHandle(AvaTarget('intercity.search', {'from': 'a' * 81})), isFalse);
      expect(nav.canHandle(const AvaTarget('aralash.home', {'query': 'олма\u0000'})), isFalse);
      expect(nav.canHandle(const AvaTarget('realty.listing', {'listingId': {'x': 1}})), isFalse);
      expect(nav.canHandle(const AvaTarget('marshrut.home', {'foo': 'bar'})), isTrue);
      expect(await nav.open(h.ctx, const AvaTarget('jobs.home', {'kind': 'cooking'})), isFalse);
      expect(h.rec.pushed, isEmpty);
    });

    testWidgets('номаълум нишон — false', (tester) async {
      final h = await _host(tester);
      final nav = AvaNavigator(deps: _allFound().deps());
      expect(nav.canHandle(const AvaTarget('marshrut.waiting')), isFalse);
      expect(await nav.open(h.ctx, const AvaTarget('marshrut.waiting')), isFalse);
      expect(h.rec.pushed, isEmpty);
    });

    testWidgets('параметрлар экранга етади', (tester) async {
      final h = await _host(tester);
      Future<Widget> openOne(AvaTarget t, {_Fakes? fakes}) async {
        h.rec.pushed.clear();
        final nav = AvaNavigator(deps: (fakes ?? _allFound()).deps());
        expect(await nav.open(h.ctx, t), isTrue, reason: t.id);
        return _pageOf(h.rec.pushed.single, h.ctx);
      }

      final ic = await openOne(const AvaTarget('intercity.search', {'from': 'Гурлан', 'to': 'Тошкент'}))
          as IntercityTaxiScreen;
      expect((ic.autoFrom, ic.autoTo), ('Гурлан', 'Тошкент'));
      final jobs = await openOne(const AvaTarget('jobs.home', {'kind': 'service', 'adId': 'ad1'})) as JobsScreen;
      expect((jobs.kind, jobs.highlightAdId), (AdKind.service, 'ad1'));
      final sm = await openOne(const AvaTarget('supermarket.group', {'groupId': 'g_rice'})) as SmGroupEntryScreen;
      expect(sm.groupId, 'g_rice');
      final rest = await openOne(const AvaTarget('restaurant.page', {'restaurantId': 'r1', 'itemId': 'd7'}))
          as RestaurantScreen;
      expect((rest.restaurant.id, rest.focusItemId), ('r1', 'd7'));
      final wo = await openOne(const AvaTarget('order.wholesale', {'orderId': 'o1'})) as WholesaleOrderDetailScreen;
      expect((wo.orderId, wo.viewerId), ('o1', _phone));
      final bk = await openOne(const AvaTarget('order.intercity', {'bookingId': 'b1'})) as IntercityTaxiScreen;
      expect(bk.openPickupForBookingId, 'b1');
      final hub = await openOne(const AvaTarget('orders.all')) as NewsHubScreen;
      expect(hub.initialTabIndex, 2);
      final w = await openOne(const AvaTarget('wallet.home')) as WalletScreen;
      expect(w.phone, _phone);
      final lh = await openOne(const AvaTarget('logistics.home')) as LogisticsHomeScreen;
      expect(lh.ownerId, _phone);
      // Релиз 154 (эга 2026-12-20): экранда қидирув йўқ — `query` эътиборсиз, экран очилади.
      expect(await openOne(const AvaTarget('price_search.home', {'query': 'гуруч'})), isA<PriceSearchScreen>());
      final tl = await openOne(const AvaTarget('tutors.home', {'subject': 'english'})) as TutorListScreen;
      expect(tl.subject, 'english');

      final f = _allFound();
      await openOne(const AvaTarget('market.home', {'marketId': 'mol', 'category': 'qoy'}), fakes: f);
      expect(f.calls.markets, ['mol|qoy']);
    });
  });

  group('модул дарвозаси', () {
    testWidgets('ёпиқ модул — false, экран йўқ, мавжуд хабар (модул id си билан)', (tester) async {
      final h = await _host(tester);
      for (final e in kAvaNavSpecs.entries.where((e) => e.value.module != null)) {
        final module = e.value.module!;
        _allModulesOpen(override: {module: ModuleStatus.soon});
        final f = _allFound();
        final nav = AvaNavigator(deps: f.deps());
        expect(await nav.open(h.ctx, AvaTarget(e.key, _sampleParams(e.value))), isFalse, reason: e.key);
        expect(f.calls.blocked, [module], reason: e.key);
      }
      expect(h.rec.pushed, isEmpty);
    });

    testWidgets('модулсиз нишонлар дарвозадан ўтмайди', (tester) async {
      final h = await _host(tester);
      ServiceConfigHolder.setForTest(defaults: ServiceModuleConfig.allHidden(kKnownModuleIds), enforce: true);
      for (final id in ['wallet.home', 'order.business', 'order.courier', 'orders.all']) {
        final f = _allFound();
        expect(await AvaNavigator(deps: f.deps()).open(h.ctx, AvaTarget(id, _sampleParams(kAvaNavSpecs[id]!))),
            isTrue,
            reason: id);
        expect(f.calls.blocked, isEmpty);
      }
      expect(h.rec.pushed, hasLength(4));
    });

    testWidgets('ресторанлар «Тез кунда»: синовчи киради, бошқаси — блок', (tester) async {
      final h = await _host(tester);
      _allModulesOpen(override: {'restaurants': ModuleStatus.soon});
      final tester1 = _Fakes(restaurantsTester: true);
      expect(await AvaNavigator(deps: tester1.deps()).open(h.ctx, const AvaTarget('restaurants.list')), isTrue);
      final other = _Fakes();
      expect(await AvaNavigator(deps: other.deps()).open(h.ctx, const AvaTarget('restaurants.list')), isFalse);
      expect(other.calls.blocked, ['restaurants']);
      expect(h.rec.pushed, hasLength(1));
    });

    testWidgets('логистика ёпиқ: сервер синовчиси киради', (tester) async {
      final h = await _host(tester);
      _allModulesOpen(override: {'logistics': ModuleStatus.soon});
      final f = _Fakes(logisticsTester: true);
      expect(await AvaNavigator(deps: f.deps()).open(h.ctx, const AvaTarget('logistics.home')), isTrue);
      final g = _Fakes();
      expect(await AvaNavigator(deps: g.deps()).open(h.ctx, const AvaTarget('logistics.home')), isFalse);
      expect(g.calls.blocked, ['logistics']);
    });

    testWidgets('суғурта: сервер босқичи ёпиқ — блок', (tester) async {
      final h = await _host(tester);
      final f = _Fakes(insurance: false);
      expect(await AvaNavigator(deps: f.deps()).open(h.ctx, const AvaTarget('car_insurance.home')), isFalse);
      expect(f.calls.blocked, ['car_insurance']);
      expect(h.rec.pushed, isEmpty);
    });

    testWidgets('бозор: таксономия дарвозаси ёпиқ (push чақирилмади) — false', (tester) async {
      final h = await _host(tester);
      final f = _allFound();
      final deps = f.deps();
      final nav = AvaNavigator(
        deps: AvaNavDeps(
          readPhone: deps.readPhone,
          openMarket: (ctx, id, {push, initialCategory = ''}) async {},
          showMessage: deps.showMessage,
          showBlocked: deps.showBlocked,
          promptPhone: deps.promptPhone,
          rootNavigator: () => null,
        ),
      );
      expect(await nav.open(h.ctx, const AvaTarget('market.home', {'marketId': 'mol'})), isFalse);
      expect(h.rec.pushed, isEmpty);
    });
  });

  group('телефон', () {
    testWidgets('телефон йўқ — needPhoneForAction йўли, экран йўқ', (tester) async {
      final h = await _host(tester);
      final phoneTargets = kAvaNavSpecs.entries.where((e) => e.value.needsPhone).toList();
      expect(phoneTargets, isNotEmpty);
      for (final e in phoneTargets) {
        final f = _Fakes(phone: '');
        expect(await AvaNavigator(deps: f.deps()).open(h.ctx, AvaTarget(e.key, _sampleParams(e.value))), isFalse,
            reason: e.key);
        expect(f.calls.phonePrompts, 1, reason: e.key);
      }
      expect(h.rec.pushed, isEmpty);
    });

    testWidgets('телефонсиз ҳам очиладиган нишон (меҳмон) — сўралмайди', (tester) async {
      final h = await _host(tester);
      final f = _allFound(phone: '');
      expect(await AvaNavigator(deps: f.deps()).open(h.ctx, const AvaTarget('realty.home')), isTrue);
      expect(f.calls.phonePrompts, 0);
    });
  });

  group('ҳеч нарса яратилмайди', () {
    test('манба: кутиш экрани йўқ, ҳар SearchingScreen(...) да tripId бор', () {
      final raw = File('lib/features/assistant/agent/ava_navigator.dart').readAsStringSync();
      // CRLF (Windows checkout, autocrlf) ҳам: `\r` қолса `//.*$` изоҳни олиб ташламасди.
      final code = raw.split(RegExp(r'\r?\n')).map((l) => l.replaceFirst(RegExp(r'//.*$'), '')).join('\n');
      expect(code.contains('MarshrutWaitingScreen'), isFalse);
      expect(code.contains('marshrut_waiting_screen'), isFalse);
      final starts = RegExp(r'\bSearchingScreen\(').allMatches(code).toList();
      expect(starts, isNotEmpty);
      for (final m in starts) {
        var depth = 0;
        var end = m.end - 1;
        for (var i = m.end - 1; i < code.length; i++) {
          if (code[i] == '(') depth++;
          if (code[i] == ')') depth--;
          if (depth == 0) {
            end = i;
            break;
          }
        }
        final args = code.substring(m.end, end);
        expect(args, contains('tripId: trip.id'));
        expect(args, isNot(contains('tripId: null')));
      }
    });

    testWidgets('order.local_taxi: фаол қидирув — ўша сафар id си билан қидирув экрани', (tester) async {
      final h = await _host(tester);
      final f = _allFound(
        trip: ActiveTrip(
          id: 'trip42',
          status: 'searching',
          userPhone: '901234567',
          taxiType: 'local',
          fromAddr: 'A',
          toAddr: 'B',
          expiresAt: DateTime.now().add(const Duration(minutes: 5)),
        ),
      );
      expect(await AvaNavigator(deps: f.deps()).open(h.ctx, const AvaTarget('order.local_taxi', {'tripId': 'trip42'})),
          isTrue);
      final page = _pageOf(h.rec.pushed.single, h.ctx) as SearchingScreen;
      expect((page.tripId, page.taxiType), ('trip42', 'local'));
    });

    testWidgets('order.local_taxi: муддати ўтган қидирув ёки тугаган — модул экрани (янги сафар йўқ)', (tester) async {
      final h = await _host(tester);
      for (final trip in [
        ActiveTrip(
          id: 't1',
          status: 'searching',
          userPhone: _phone,
          taxiType: 'local',
          expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
        ),
        const ActiveTrip(id: 't2', status: 'completed', userPhone: _phone, taxiType: 'local'),
      ]) {
        h.rec.pushed.clear();
        final f = _allFound(trip: trip);
        expect(await AvaNavigator(deps: f.deps()).open(h.ctx, AvaTarget('order.local_taxi', {'tripId': trip.id})),
            isTrue);
        expect(_pageOf(h.rec.pushed.single, h.ctx), isA<LocalTaxiScreen>());
      }
    });

    testWidgets('order.local_taxi: бошқанинг ёки маршрут сафари — очилмайди', (tester) async {
      final h = await _host(tester);
      for (final trip in [
        const ActiveTrip(id: 't1', status: 'accepted', userPhone: '998907777777', taxiType: 'local'),
        const ActiveTrip(id: 't1', status: 'accepted', userPhone: _phone, taxiType: 'marshrut'),
        const ActiveTrip(id: 't1', status: 'accepted', userPhone: '', taxiType: 'local'),
      ]) {
        final f = _allFound(trip: trip);
        expect(await AvaNavigator(deps: f.deps()).open(h.ctx, const AvaTarget('order.local_taxi', {'tripId': 't1'})),
            isFalse);
        expect(f.calls.messages, ['ai_nav_not_found']);
      }
      expect(h.rec.pushed, isEmpty);
    });

    testWidgets('marshrut.home — фақат қидирув экрани (кутиш экрани эмас)', (tester) async {
      final h = await _host(tester);
      expect(await AvaNavigator(deps: _allFound().deps()).open(h.ctx, const AvaTarget('marshrut.home')), isTrue);
      final page = _pageOf(h.rec.pushed.single, h.ctx);
      expect(page, isA<MarshrutTaxiScreen>());
      _expectNotBlocked(page);
    });
  });

  group('топилмади / хато', () {
    testWidgets('эълон/маҳсулот/сафар йўқ ёки ўқиш хатоси — хабар, экран йўқ', (tester) async {
      final h = await _host(tester);
      final targets = [
        const AvaTarget('realty.listing', {'listingId': 'l1'}),
        const AvaTarget('shop.item', {'itemId': 'i1'}),
        const AvaTarget('order.local_taxi', {'tripId': 't1'}),
      ];
      for (final t in targets) {
        final none = _Fakes();
        expect(await AvaNavigator(deps: none.deps()).open(h.ctx, t), isFalse, reason: t.id);
        expect(none.calls.messages, ['ai_nav_not_found'], reason: t.id);
        final thrown = _Fakes(throwOnLoad: true);
        expect(await AvaNavigator(deps: thrown.deps()).open(h.ctx, t), isFalse, reason: t.id);
        expect(thrown.calls.messages, ['ai_nav_not_found'], reason: t.id);
      }
      expect(h.rec.pushed, isEmpty);
    });

    testWidgets('ресторан тасдиқланмаган — мавжуд «вақтинча мавжуд эмас», false', (tester) async {
      final h = await _host(tester);
      final f = _Fakes(restaurant: Restaurant.fromMap('r1', const {'name': 'Кафе', 'status': 'pending'}));
      expect(
        await AvaNavigator(deps: f.deps()).open(h.ctx, const AvaTarget('restaurant.page', {'restaurantId': 'r1'})),
        isFalse,
      );
      expect(h.rec.pushed, isEmpty);
    });

    testWidgets('сўров формаси: манзил координатаси йўқ — хабар + профил, экран йўқ', (tester) async {
      final h = await _host(tester);
      final f = _Fakes(address: const UserAddress());
      expect(await AvaNavigator(deps: f.deps()).open(h.ctx, const AvaTarget('demand.composer')), isFalse);
      expect(f.calls.messages, ['intent_need_address']);
      expect(f.calls.profileOpens, 1);
      expect(h.rec.pushed, isEmpty);
    });

    testWidgets('сўров формаси: матн ядро модулига тушса — intent олдиндан тўлдирилади', (tester) async {
      final h = await _host(tester);
      const intent = IntentResult(
        rawText: 'сантехник керак',
        module: DemandModule.service,
        categoryId: 'plumber',
        coreReady: true,
      );
      final f = _Fakes(address: _gpsAddress, intent: intent);
      expect(
        await AvaNavigator(deps: f.deps()).open(h.ctx, const AvaTarget('demand.composer', {'intent': 'сантехник керак'})),
        isTrue,
      );
      final page = _pageOf(h.rec.pushed.single, h.ctx) as DemandComposerScreen;
      expect(page.intent?.categoryId, 'plumber');
      expect(page.initialLocation?.lat, 41.5);
    });
  });

  testWidgets('икки марта босиш — иккинчи экран очилмайди (1 с)', (tester) async {
    final h = await _host(tester);
    var now = DateTime(2026, 12, 15, 12);
    final f = _Fakes(now: () => now);
    final nav = AvaNavigator(deps: f.deps());
    expect(await nav.open(h.ctx, const AvaTarget('realty.home')), isTrue);
    now = now.add(const Duration(milliseconds: 300));
    expect(await nav.open(h.ctx, const AvaTarget('realty.home')), isFalse);
    now = now.add(const Duration(seconds: 2));
    expect(await nav.open(h.ctx, const AvaTarget('ev.map')), isTrue);
    expect(h.rec.pushed, hasLength(2));
  });
}
