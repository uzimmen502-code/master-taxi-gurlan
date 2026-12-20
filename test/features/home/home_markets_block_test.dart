// STAGE 12 (эга, 2026-11-16) + «енгил дизайн» (эга 2026-11-20): «Бозорлар» блоки,
// Улгуржи/Хитой/Уй-жой плиткалари ва бўлимлари олиб ташланди.
import 'dart:convert';
import 'dart:io';

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/features/home/home_services_catalog.dart';
import 'package:ava_gurlan/features/home/widgets/home_lite_cards.dart';
import 'package:ava_gurlan/features/home/widgets/home_markets_block.dart';
import 'package:ava_gurlan/features/home/widgets/service_spotlight_item.dart';
import 'package:ava_gurlan/features/markets/domain/market_taxonomy.dart';
import 'package:ava_gurlan/models/service_module_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, String> _n(String s) => {'uz_Cyrl': '$s-cyr', 'uz_Latn': '$s-lat', 'ru': '$s-ru'};

final _taxonomy = MarketTaxonomy.fromMap({
  'version': 1,
  'markets': {
    for (final id in ['livestock', 'auto', 'farm', 'electronics', 'appliances'])
      id: {'moduleId': '${id}_market', 'order': 1, 'names': _n(id), 'slogan': _n('$id-slogan')},
    'meat': {
      'moduleId': 'meat_market',
      'order': 3,
      'names': _n('meat'),
      'slogan': _n('meat-slogan'),
      'sloganNoOrder': _n('meat-noorder'),
    },
  },
});

// Эга тартиби (2026-11-28): Супермаркет, [саватча], Электроника, Маиший техника, Деҳқон, Гўшт, Мол, Хизматлар,
// Мошина, Уй-жой, Тилла бозори (эга 2026-12-18, 2-тур: Уй-жойдан кейин), Улгуржи, Заводлар, Хитой товарлари.
// «Аралаш бозор» карточкаси йўқ.
const _order = ['supermarket', 'electronics', 'appliances', 'farm', 'meat', 'livestock', 'services', 'auto', 'realty', 'gold', 'wholesale', 'factories', 'china'];
const _allIds = [
  'supermarket',
  'electronics_market',
  'appliances_market',
  'farm_market',
  'meat_market',
  'livestock_market',
  'jobs',
  'auto_market',
  'realty',
  'gold_market',
  'wholesale_market',
  'business_map',
  'china_market',
];

Finder _card(String id) => find.byKey(ValueKey('home_lite_card_market_$id'));

Future<List<HomeMarketEntry>> _pump(
  WidgetTester t, {
  bool Function(String)? isVisible,
  Future<MarketTaxonomy> Function()? load,
  HomeLiteCardData? basket,
  HomeLiteCardData? smBasket,
  bool animate = false,
}) async {
  final opened = <HomeMarketEntry>[];
  await t.pumpWidget(MaterialApp(
    // Анимация қатлами (эга 2026-12-01) тўхтовсиз кадр сўрайди — pumpAndSettle учун сукут ўчиқ.
    builder: (context, child) => animate ? child! : MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
    home: Scaffold(
      body: SingleChildScrollView(
        child: HomeMarketsBlock(
          onOpen: opened.add,
          isVisible: isVisible,
          basketCard: basket,
          supermarketBasketCard: smBasket,
          // «AVA Супермаркет» (эга 2026-11-20): сервер рухсати — тестда доим бор.
          loadSupermarketAccess: () async => true,
          loadTaxonomy: load ?? () async => _taxonomy,
        ),
      ),
    ),
  ));
  if (animate) {
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  } else {
    await t.pumpAndSettle();
  }
  return opened;
}

void main() {
  tearDown(ServiceConfigHolder.resetForTest);

  group('HomeMarketsBlock', () {
    testWidgets('ҳаммаси кўринса — 13 карточка эга тартибида (Супермаркет тепада, йиғилмайди)', (t) async {
      await t.binding.setSurfaceSize(const Size(400, 1800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await _pump(t, isVisible: (_) => true);
      expect(find.byKey(const ValueKey('home_markets_block')), findsOneWidget);
      expect(find.text('home_markets_block_title'), findsOneWidget);
      final ys = [for (final id in _order) t.getTopLeft(_card(id)).dy];
      for (var i = 1; i < ys.length; i++) {
        expect(ys[i], greaterThan(ys[i - 1]), reason: _order[i]);
      }
      expect(kHomeMarketEntries.map((e) => e.id).toList(), _order);
      expect(kHomeMarketEntries.map((e) => e.moduleId).toList(), _allIds);
    });

    // Эга 2026-12-03 (12-01 «доимий» бекор): Супермаркет ҳам «Ҳудудлар ва хизматлар» дарвозасига бўйсунади.
    testWidgets('дарвоза: фақат кўринадиган модул карточкаси; Супермаркет ҳам дарвоза бўйича (эга 2026-12-03)', (t) async {
      await _pump(t, isVisible: (id) => id == 'meat_market' || id == 'china_market' || id == 'jobs');
      expect(_card('meat'), findsOneWidget);
      expect(_card('china'), findsOneWidget);
      expect(_card('services'), findsOneWidget);
      expect(_card('supermarket'), findsNothing, reason: 'эга 2026-12-03: модул ёпиқ — кўринмайди');
      for (final id in ['livestock', 'auto', 'farm', 'electronics', 'appliances', 'realty', 'wholesale', 'factories']) {
        expect(_card(id), findsNothing, reason: id);
      }
      await _pump(t, isVisible: (id) => id == 'supermarket');
      expect(_card('supermarket'), findsOneWidget, reason: 'модул очиқ — кўринади');
      expect(_card('meat'), findsNothing);
    });

    testWidgets('сукут — HomeModuleGate.showInGrid (ServiceConfigHolder, enforce)', (t) async {
      ServiceConfigHolder.setForTest(
        defaults: ServiceModuleConfig({
          for (final id in _allIds) id: ModuleStatus.hidden,
          'auto_market': ModuleStatus.enabled,
          'business_map': ModuleStatus.comingSoon,
          'cheap_products_home': ModuleStatus.enabled,
        }),
        enforce: true,
      );
      await _pump(t);
      expect(_card('auto'), findsOneWidget);
      expect(_card('factories'), findsOneWidget, reason: 'Заводлар — business_map дарвозаси');
      expect(_card('aralash'), findsNothing, reason: 'эга 2026-11-28: «Аралаш бозор» карточкаси олиб ташланди');
      expect(_card('realty'), findsNothing);
      expect(_card('wholesale'), findsNothing);
      expect(_card('services'), findsNothing, reason: 'Хизматлар бозори — jobs дарвозаси');
    });

    testWidgets('босилганда — шу карточка ёзуви чақирувчига', (t) async {
      final opened = await _pump(t, isVisible: (_) => true);
      for (final id in ['china', 'meat', 'services', 'factories']) {
        await t.ensureVisible(_card(id));
        await t.pumpAndSettle();
        await t.tap(_card(id));
      }
      expect(opened.map((e) => e.id).toList(), ['china', 'meat', 'services', 'factories']);
      expect(opened.last.moduleId, 'business_map');
    });

    HomeLiteCardData basket(void Function() onTap) =>
        HomeLiteCardData(id: 'holiday', title: 'basket', caption: 'hb', icon: Icons.celebration_rounded, onTap: onTap);

    testWidgets('саватча карточкаси (эга 2026-11-28): Супермаркетдан кейин, Электроникадан олдин; босилса — ўз onTap', (t) async {
      await t.binding.setSurfaceSize(const Size(400, 1800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      var taps = 0;
      await _pump(t, isVisible: (_) => true, basket: basket(() => taps++));
      final b = find.byKey(const ValueKey('home_lite_card_holiday'));
      expect(b, findsOneWidget);
      expect(t.getTopLeft(b).dy, greaterThan(t.getTopLeft(_card('supermarket')).dy));
      expect(t.getTopLeft(b).dy, lessThan(t.getTopLeft(_card('electronics')).dy));
      await t.tap(b);
      expect(taps, 1);
    });

    testWidgets('саватча: бошқа бозорлар ёпиқ бўлса ҳам — Супермаркетдан кейин', (t) async {
      await _pump(t, isVisible: (id) => id == 'electronics_market' || id == 'supermarket', basket: basket(() {}));
      final b = find.byKey(const ValueKey('home_lite_card_holiday'));
      expect(t.getTopLeft(b).dy, greaterThan(t.getTopLeft(_card('supermarket')).dy));
      expect(t.getTopLeft(b).dy, lessThan(t.getTopLeft(_card('electronics')).dy));
      await _pump(t, isVisible: (_) => false, basket: basket(() {}));
      expect(find.byKey(const ValueKey('home_markets_block')), findsOneWidget);
      expect(b, findsOneWidget);
      await _pump(t, isVisible: (_) => true);
      expect(b, findsNothing, reason: 'basketCard null — карточка йўқ');
    });

    // Эга 2026-12-01: «саватча карточкаси бўлиши шарт» + иккала карточка устида одамчалар анимацияси.
    final overlay = find.byKey(const ValueKey('home_crowd_overlay_paint'));
    final b = find.byKey(const ValueKey('home_lite_card_holiday'));

    testWidgets('Супермаркет кўринса — саватча basketCard null бўлса ҳам остида; иккаласи устида анимация', (t) async {
      var taps = 0;
      await _pump(t, isVisible: (id) => id == 'supermarket' || id == 'electronics_market', smBasket: basket(() => taps++), animate: true);
      expect(b, findsOneWidget);
      expect(t.getTopLeft(b).dy, greaterThan(t.getTopLeft(_card('supermarket')).dy));
      expect(t.getTopLeft(b).dy, lessThan(t.getTopLeft(_card('electronics')).dy));
      expect(overlay, findsOneWidget);
      // Қатлам босишга халақит бермайди: иккала карточка ҳам босилади.
      await t.tap(b);
      expect(taps, 1);
      final opened = await _pump(t, isVisible: (id) => id == 'supermarket', smBasket: basket(() {}), animate: true);
      expect(overlay, findsOneWidget);
      await t.tap(_card('supermarket'));
      expect(opened.single.id, 'supermarket');
      await t.pumpWidget(const SizedBox()); // тикерни тўхтатиш
    });

    testWidgets('супермаркет модули ёпиқ — Супермаркет ва унинг саватчаси кўринмайди (эга 2026-12-03)', (t) async {
      await _pump(t, isVisible: (id) => id == 'electronics_market', smBasket: basket(() {}), animate: true);
      expect(_card('supermarket'), findsNothing);
      expect(b, findsNothing);
      expect(_card('electronics'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('«ҳаракатни камайтириш» ёқилган — карточкалар бор, анимация қатлами йўқ', (t) async {
      await _pump(t, isVisible: (id) => id == 'supermarket', smBasket: basket(() {}));
      expect(_card('supermarket'), findsOneWidget);
      expect(b, findsOneWidget);
      expect(overlay, findsNothing);
    });
    testWidgets('изоҳ: 11 та карта — lang калити; расм ўрни ҚАТЪИЙ 100×64, карточка ҚАТЪИЙ kHomeLiteCardHeight (эга 2026-11-28)', (t) async {
      await t.binding.setSurfaceSize(const Size(400, 1600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await _pump(t, isVisible: (_) => true);
      for (final e in kHomeMarketEntries) {
        final cap = t.widget<Text>(find.byKey(ValueKey('home_lite_caption_market_${e.id}'))).data!;
        expect(cap, e.sloganKey);
        final img = t.getSize(find.byKey(ValueKey('home_lite_image_market_${e.id}')));
        expect(img.width, 100);
        expect(img.height, 64, reason: 'расм чўзилмайди');
        expect(t.getSize(_card(e.id)).height, kHomeLiteCardHeight, reason: 'ҳамма карточка бир хил баландликда');
      }
      expect(kHomeMarketEntries.firstWhere((e) => e.id == 'services').sloganKey, 'home_market_services_slogan');
    });

    testWidgets('таксономия юкланмаса ҳам — карточкалар қолади, crash йўқ', (t) async {
      await _pump(t, isVisible: (_) => true, load: () async => throw StateError('offline'));
      expect(_card('electronics'), findsOneWidget);
      expect(find.byKey(const ValueKey('home_lite_caption_market_electronics')), findsOneWidget);
    });
  });

  group('taxonomyMarketSlogan', () {
    final meat = _taxonomy.market('meat');
    test('буюртма ёқилмаган — sloganNoOrder; ёқилган — slogan', () {
      expect(kMarketInAppOrderingEnabled, isFalse);
      expect(taxonomyMarketSlogan(meat, 'ru'), 'meat-noorder-ru');
      expect(taxonomyMarketSlogan(meat, 'uz_Latn', inAppOrdering: true), 'meat-slogan-lat');
    });
    test('sloganNoOrder йўқ — slogan; def йўқ — бўш', () {
      expect(taxonomyMarketSlogan(_taxonomy.market('farm'), 'ru'), 'farm-slogan-ru');
      expect(taxonomyMarketSlogan(null, 'ru'), '');
    });
    test('MarketDef sloganNoOrder ўқилади (ихтиёрий)', () {
      expect(meat!.sloganNoOrder['uz_Cyrl'], 'meat-noorder-cyr');
      expect(_taxonomy.market('auto')!.sloganNoOrder, isEmpty);
    });
  });

  testWidgets('хизматлар қатори: Улгуржи/Хитой/Уй-жой йўқ; buildHomeServices (Барча хизматлар) ўзгармаган',
      (t) async {
    late List<ServiceSpotlightItem> all;
    await t.pumpWidget(MaterialApp(
      home: Builder(builder: (context) {
        all = buildHomeServices(
          context,
          a: HomeServiceActions(
            push: (_) async {},
            openModule: (_) async {},
            openYukModule: (_, __) async {},
            openPayment: (_) async {},
            openDating: () async {},
            showComingSoon: () {},
          ),
        );
        return const SizedBox();
      }),
    ));
    final row = homeRowServices(all).map((e) => e.moduleId).toSet();
    // «Барча хизматлар» экрани (плиткалар) — тўлиқ рўйхат ўзгармаган.
    final full = all.map((e) => e.moduleId).toSet();
    for (final id in ['wholesale_market', 'china_market', 'realty']) {
      expect(row.contains(id), isFalse, reason: id);
      expect(full.contains(id), isTrue, reason: id);
    }
    expect(row.contains('cheap_products_home'), isTrue);
    expect(row.length, all.length - 3);
    // Эга 2026-11-28: «Барча хизматлар» экранида курьер тугмаси йўқ; бошқалари ўзгармаган.
    final screen = allServicesScreenItems(all).map((e) => e.moduleId).toList();
    expect(screen.contains('courier'), isFalse);
    expect(full.contains('courier'), isTrue, reason: 'модулнинг ўзи каталогда қолади');
    expect(screen.length, all.length - 1);
    // Маҳаллий такси ва маршрут такси — бош экрандаги «Транспорт» карточкаси расми.
    final byId = {for (final e in all) e.moduleId: e};
    expect(byId['local_taxi']!.imagePath, 'assets/images/home/card_local_taxi_v1.webp');
    expect(byId['marshrut']!.imagePath, 'assets/images/home/card_marshrut_v1.webp');
  });

  group('home_screen.dart манбаси', () {
    final src = File('lib/features/home/home_screen.dart').readAsStringSync();
    // Эга 2026-11-20 «енгил дизайн»: AvaTopBar → тасдиқ/буюртма/ҳамён↔баннер → қидирув → «Бозорлар» →
    // «Эълон ва хизматлар» → «Транспорт ва логистика» → «Янги эълонлар» → «Бошқа хизматлар» → «Барча хизматларни кўриш».
    test('тартиб — эга жойлашуви', () {
      final top = RegExp(r'AvaTopBar\(\s*onPickRegion').firstMatch(src)?.start ?? -1;
      final searchRe = RegExp(r'HomeGlobalSearchBar\(\s*key:');
      final search = searchRe.firstMatch(src)?.start ?? -1;
      final confirm = src.indexOf('const CustomerConfirmBanner()');
      final order = src.indexOf('_ActiveOrderSlot(onOpen:');
      // Эга 2026-11-30: ҳамён ↔ баннер жойи — тепа карусел (ҳамён — битта слайд).
      final ticker = src.indexOf('HomeTopCarousel(');
      final block = src.indexOf('HomeMarketsBlock(onOpen: _openHomeMarket, basketCard: _basketCard(), supermarketBasketCard: _basketCardData(), holidayMarketCard: _holidayMarketCard(),');
      final adMarkets = src.indexOf('_adCarousel(HomeAdPlacement.markets)');
      final adServices = src.indexOf('_adCarousel(HomeAdPlacement.services)');
      final adTransport = src.indexOf('_adCarousel(HomeAdPlacement.transport)');
      // Эга 2026-11-29: реклама кўпайса — «Эълон ва хизматлар» олдида 4-карусел (Аралаш тасмасидан кейин).
      final adBeforeServices = src.indexOf('_adCarousel(HomeAdPlacement.beforeServices)');
      final ads = src.indexOf("ValueKey('home_section_ads_services')");
      final transport = src.indexOf("ValueKey('home_section_transport')");
      final adsStrip = src.indexOf("titleKey: 'home_section_ads'");
      final aralash = src.indexOf('HomeMarketSection(');
      final ev = src.indexOf('HomeEvSection(');
      final biz = src.indexOf('HomeBusinessSection(');
      final avagram = src.indexOf('HomeAvagramSection(');
      final header = src.indexOf('HomeAllServicesHeader(');
      // Эга 2026-11-20 (2-тур): Аралаш тасмаси «Бозорлар»дан кейин; EV / Бизнес / AVAGram бўлимлари аввалгидек қайтди.
      // Эга 2026-11-28: «Барча хизматлар ›» — алоҳида қатор эмас, «Бозорлар» сарлавҳаси қаторининг ўнг четида
      // (HomeMarketsBlock titleTrailing); пастда йўқ (битта).
      final trailing = src.indexOf('titleTrailing: HomeAllServicesHeader(');
      expect(trailing, greaterThan(block));
      expect(trailing + 'titleTrailing: '.length, header);
      // Эга 2026-11-28: реклама каруселлари — «Бозорлар»дан кейин (Аралаш тасмасидан олдин), «Эълон ва хизматлар» ва «Транспорт»дан кейин.
      final all = [top, confirm, order, ticker, search, block, adMarkets, aralash, adBeforeServices, ads, adServices, transport, adTransport, adsStrip, ev, biz, avagram];
      expect(RegExp(r'_adCarousel\(HomeAdPlacement\.').allMatches(src).length, 4);
      // Заводлар / Вакансиялар алоҳида бўлимлари олиб ташланди (карточкалар рўйхатларга кўчди).
      expect(src.contains("ValueKey('home_section_factories')"), isFalse);
      expect(src.contains("ValueKey('home_section_vacancies')"), isFalse);
      expect(RegExp(r'HomeAllServicesHeader\(').allMatches(src).length, 1);
      expect(all.every((i) => i > 0), isTrue, reason: '$all');
      for (var i = 1; i < all.length; i++) {
        expect(all[i], greaterThan(all[i - 1]), reason: 'index $i');
      }
      expect(src.contains('HomeServicesOlxRow('), isFalse, reason: 'доира плиткалар бош саҳифада йўқ');
      expect(src.contains('onTap: _openAllServices'), isTrue);
      // `child:` — эга 2026-12-04: майдонча гаплар чегараси калити учун KeyedSubtree ичида (битталиги ўзгармайди).
      expect(RegExp(r'^\s*(child: )?HomeGlobalSearchBar\(', multiLine: true).allMatches(src).length, 1);
      expect(searchRe.allMatches(src).length, 1);
      expect(src.contains('items: homeRowServices(buildHomeServices('), isTrue);
    });
    test('карточкага алмашган бўлимлар йўқ; Аралаш/EV/Бизнес/AVAGram/«Янги эълонлар» бор; ресторан тасмаси бор (байроқ)', () {
      expect(src.contains('if (kHomeShowRestaurantsStrip) ...['), isTrue);
      expect(src.contains('const bool kHomeShowRestaurantsStrip = true;'), isTrue); // эга 2026-11-20 «б»
      expect(src.contains('const bool kHomeShowNewAdsStrip = true;'), isTrue);
      expect(src.contains('onOpenAd: _openMarketAd'), isTrue);
      expect(src.contains('onAddMine: () => _openMyBusinesses()'), isTrue);
      for (final w in [
        'HomeWholesaleSection(',
        'HomeRealtySection(',
        'HomeDatingSection(',
        'HomeIntercitySection(',
        'HomeYukLocalSection(',
        "titleKey: 'home_section_services'",
      ]) {
        expect(src.contains(w), isFalse, reason: w);
      }
      expect(RegExp(r'HomeAdsSection\(').allMatches(src).length, 1);
      expect(src.contains("adType: 'ad'"), isTrue);
    });
    test('карточка йўналиши — мавжуд, дарвозали helper\'лар', () {
      expect(src.contains('await openMarket(context, taxonomyId, push: _push);'), isTrue);
      expect(src.contains("await _openGated('realty', const RealtyScreen());"), isTrue);
      expect(src.contains('await _openWholesale(WholesaleProduct.marketWholesale);'), isTrue);
      expect(src.contains('await _openWholesale(WholesaleProduct.marketChina);'), isTrue);
      expect(src.contains("await _openGated('business_map', const FactoriesScreen());"), isTrue);
      // Хизматлар бозори — мавжуд хизматлар рўйхати (jobs, kind=service).
      expect(src.contains("await _openGated('jobs', const JobsScreen(kind: AdKind.service));"), isTrue);
    });
    // Эга 2026-12-06: «Менинг ҳафталик харид саватчам» → «FOOD City»; дарвоза — Супермаркет карточкасиники.
    // Туғилган кун режими карточка ва экранга бир манбадан (_birthdayBasket) кетади.
    test('FOOD City карточкаси: ягона фабрика; босилса — Супермаркет дарвозаси, кейин «Озиқ-овқат» экрани', () {
      expect(src.contains('HomeLiteCardData _basketCardData() => foodCityHomeCard(context, birthday: _birthdayBasket, onTap: _openFoodCity);'), isTrue);
      final open = src.indexOf('Future<void> _openFoodCity() async {');
      expect(open, greaterThan(0));
      final rest = src.substring(open);
      final body = rest.substring(0, RegExp(r'\r?\n  \}\r?\n').firstMatch(rest)!.start);
      expect(body.contains("if (!HomeModuleGate.canOpen('supermarket')) {"), isTrue);
      expect(body.contains("HomeModuleGate.onTapBlocked(context, 'supermarket');"), isTrue);
      expect(body.contains('await openFoodCity(Navigator.of(context), birthday: _birthdayBasket);'), isTrue);
      expect(src.contains('openHolidayBasket(Navigator.of(context))'), isFalse, reason: 'карточка энди саватчани очмайди');
    });
    // Эга 2026-12-06 «модул ёпиқ бўлса кўринмасин»: 2026-11-28 «Админ устун бўлсин» клиент истисноси бекор —
    // Супермаркет ва FOOD City модул ёпиқ ҳудудда ҳамма учун (админ ҳам) кўринмайди ва очилмайди.
    test('Супермаркет / FOOD City: админ истисноси йўқ — фақат модул дарвозаси', () {
      expect(src.contains('_smAdmin'), isFalse);
      expect(src.contains('isAdminOrSuperadmin'), isFalse, reason: 'бош саҳифа супермаркет учун ролга қарамайди');
      expect(src.contains('adminBypass'), isFalse);
      // Байрам/саватча ҳолати — фақат модул очиқлиги (админ ҳам эмас).
      expect(src.contains("smOpenable: ServiceConfigHolder.isOpenable('supermarket'),"), isTrue);
      // «Бозорлар» карточкаси босилганда — фақат модул дарвозаси.
      final sm = src.indexOf("case 'supermarket':");
      expect(sm, greaterThan(0));
      final smCase = src.substring(sm, src.indexOf('await openSupermarket(context);', sm));
      expect(smCase.contains("if (!HomeModuleGate.canOpen('supermarket')) {"), isTrue);
      expect(smCase.contains('&&'), isFalse);
      // Телефондаги охирги саватча ҳолати модул ёпиқ бўлса FOOD City карточкасини чиқармайди.
      expect(
          src.contains(
              "!_holidayState.holiday || !ServiceConfigHolder.isOpenable('supermarket') ? null : _basketCardData();"),
          isTrue);
    });
  });

  test('lang: калитлар 3 тилда, эга матнлари (2026-11-20)', () {
    Map<String, dynamic> read(String l) =>
        jsonDecode(File('assets/lang/$l.json').readAsStringSync()) as Map<String, dynamic>;
    final cyr = read('uz_Cyrl'), lat = read('uz_Latn'), ru = read('ru');
    for (final e in kHomeMarketEntries) {
      for (final m in [cyr, lat, ru]) {
        expect((m[e.titleKey] as String?)?.isNotEmpty, isTrue, reason: e.titleKey);
        expect((m[e.sloganKey] as String?)?.isNotEmpty, isTrue, reason: e.sloganKey);
      }
    }
    expect(cyr['home_markets_block_title'], 'Бозорлар');
    expect(lat['home_markets_block_title'], 'Bozorlar');
    expect(ru['home_markets_block_title'], 'Рынки');
    expect(cyr['home_search_hint_ava'], 'Маҳсулот ёки хизмат қидиринг');
    expect(lat['home_search_hint_ava'], 'Mahsulot yoki xizmat qidiring');
    expect(ru['home_search_hint_ava'], 'Найдите товар или услугу');
    // Эга берган изоҳлар (uz_Cyrl айнан).
    const owner = {
      'home_market_electronics_slogan': 'Телефон, компьютер ва гаджетлар',
      'home_market_auto_slogan': 'Автомобил ва эҳтиёт қисмлар',
      'home_market_livestock_slogan': 'Қорамол, қўй, эчки ва парранда — эгасидан',
      'home_market_meat_slogan': 'Гўшт ва балиқ — яқин сотувчилардан',
      'home_market_farm_slogan': 'Мева, сабзавот ва дон — деҳқондан',
      'home_market_appliances_slogan': 'Уй учун техника бир жойда',
      'home_market_services_slogan': 'Усталар ва мутахассислар хизматидан фойдаланинг',
      'home_market_realty_slogan': 'Сотиб олиш, сотиш ва ижара',
      'home_market_wholesale_slogan': 'Катта партияда қулай харид',
      // G2 (2026-12-20): Хитой бозорида буюртма йўқ — шиорда «буюртма» эмас (R3 1-тўплам очиқ масаласи).
      'home_market_china_slogan': 'Хитой маҳсулотлари ва сотувчилари',
      'home_market_aralash_slogan': 'Барча бозорлардаги таклифлар',
      'home_market_services_title': 'Хизматлар бозори',
      'home_market_china_title': 'Хитой товарлари бозори',
    };
    owner.forEach((k, v) => expect(cyr[k], v, reason: k));
    // Янги лотин алифбоси (Ö Ğ Ş Ç): эски ' белгили o'/g' ва sh/ch йўқ.
    for (final e in kHomeMarketEntries) {
      final v = (lat[e.sloganKey] as String) + (lat[e.titleKey] as String);
      expect(RegExp("[oOgG]['ʻ‘]").hasMatch(v), isFalse, reason: v);
      expect(RegExp(r'sh|ch|Sh|Ch').hasMatch(v), isFalse, reason: v);
    }
    // Карточка расмлари мавжуд (Хизматлар бозори — вақтинча иконка, эга расм бергунча).
    for (final e in kHomeMarketEntries) {
      if (e.imagePath == null) {
        expect(e.icon, isNotNull, reason: e.id);
        continue;
      }
      expect(File(e.imagePath!).existsSync(), isTrue, reason: e.imagePath);
    }
  });

  // Эга 2026-12-03 (12-01 «доимий кўринсин» бекор): модул ёпиқ — Супермаркет йўқ. Эга 2026-12-06: админга ҳам йўқ.
  test('visibleHomeMarkets: Супермаркет — фақат дарвоза бўйича; очиқ бўлса биринчи', () {
    bool smClosed(String id) => id != 'supermarket';
    expect(visibleHomeMarkets(smClosed).any((e) => e.id == 'supermarket'), isFalse);
    expect(visibleHomeMarkets(smClosed, supermarketAllowed: true).any((e) => e.id == 'supermarket'), isFalse, reason: 'сервер рухсати кўринишга таъсир қилмайди');
    expect(visibleHomeMarkets((_) => true).first.id, 'supermarket');
    expect(visibleHomeMarkets((_) => false), isEmpty);
    expect(visibleHomeMarkets(smClosed).length, kHomeMarketEntries.length - 1, reason: 'бошқа бозорларга таъсир йўқ');
  });

  // Эга 2026-12-06 «модул ёпиқ бўлса кўринмасин»: админ ҳам (сервер `getSupermarketAccess` админга рухсат берса ҳам)
  // Супермаркет ва FOOD City карточкаларини кўрмайди; блокда ролга боғлиқ параметр йўқ.
  testWidgets('модул ёпиқ, сервер рухсати бор (админ) — Супермаркет ҳам, FOOD City ҳам йўқ; рухсат сўралмайди', (t) async {
    var asked = 0;
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: Builder(
      builder: (context) => HomeMarketsBlock(
        onOpen: (_) {},
        isVisible: (id) => id != 'supermarket',
        supermarketBasketCard: foodCityHomeCard(context, birthday: false, onTap: () {}),
        loadSupermarketAccess: () async { asked++; return true; },
        loadTaxonomy: () async => _taxonomy,
      ),
    )))));
    await t.pumpAndSettle();
    expect(asked, 0);
    expect(find.byKey(const ValueKey('home_lite_card_market_supermarket')), findsNothing);
    expect(find.byKey(const ValueKey('home_lite_card_foodcity')), findsNothing);
    // Бошқа бозорлар жойида.
    expect(find.byKey(const ValueKey('home_markets_block')), findsOneWidget);

    // Модул очиқ — иккаласи ҳам бор (FOOD City Супермаркетдан кейин).
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: HomeMarketsBlock(
          onOpen: (_) {},
          isVisible: (_) => true,
          supermarketBasketCard: foodCityHomeCard(context, birthday: false, onTap: () {}),
          loadSupermarketAccess: () async => true,
          loadTaxonomy: () async => _taxonomy,
        ),
      ),
    )))));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('home_lite_card_market_supermarket')), findsOneWidget);
    expect(find.byKey(const ValueKey('home_lite_card_foodcity')), findsOneWidget);
  });
}
