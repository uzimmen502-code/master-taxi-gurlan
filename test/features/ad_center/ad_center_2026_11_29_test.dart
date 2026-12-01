// Эга 2026-11-29: «Реклама бериш» маркази (битта марказ, жой кўриниб турсин), бош экран каруселлари чекловсиз
// (тақсимлаш, 4-карусел), «Менинг рекламаларим» барча жойлар, тепа банер — пуллик реклама айланиши.
import 'package:ava_gurlan/features/ad_center/ad_center_my_ads_screen.dart';
import 'package:ava_gurlan/features/ad_center/ad_center_screen.dart';
import 'package:ava_gurlan/features/ad_center/home_banner_paid.dart';
import 'package:ava_gurlan/features/ad_center/home_ticker_paid.dart';
import 'package:ava_gurlan/features/home/widgets/home_ad_carousel.dart';
import 'package:ava_gurlan/features/home/widgets/home_info_ticker.dart';
import 'package:ava_gurlan/features/splash_ad/splash_ad_purchase_service.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_clip.dart';
import 'package:ava_gurlan/features/tv_market/services/tv_ad_service.dart';
import 'package:ava_gurlan/models/home_ticker_ad.dart';
import 'package:ava_gurlan/services/push_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

TvClip _clip(String id,
        {String tier = 'home',
        String category = 'ad',
        String status = 'active',
        DateTime? expiresAt,
        DateTime? createdAt}) =>
    TvClip(
      id: id,
      videoUrl: '',
      posterUrl: '',
      title: 'T$id',
      price: 0,
      districtId: '',
      districtLabel: '',
      ownerPhone: '998901234567',
      ownerName: '',
      category: category,
      adTier: tier,
      status: status,
      expiresAt: expiresAt,
      createdAt: createdAt,
      adDurationDays: 7,
    );

class _FakePrices implements AdCenterPriceSource {
  _FakePrices({this.splash, this.ticker, this.banner, this.failTv = false});

  final SplashAdPurchaseInfo? splash;
  final SplashAdPurchaseInfo? ticker;
  final SplashAdPurchaseInfo? banner;
  final bool failTv;
  final asked = <String>[];

  @override
  Future<SplashAdPurchaseInfo> splashInfo(String placement) async {
    asked.add(placement);
    final v = switch (placement) {
      AdPlacementIds.homeTopTicker => ticker,
      AdPlacementIds.homeBanner => banner,
      _ => splash,
    };
    if (v == null) throw StateError('offline');
    return v;
  }

  @override
  Future<({Map<String, Map<int, int>> pricing, Map<String, num> scope})> tvPricing() async {
    if (failTv) throw StateError('offline');
    return (
      pricing: {
        'basic': {7: 20000, 15: 30000, 30: 50000},
        'home': {7: 50000, 15: 75000, 30: 100000},
        'premium': {7: 75000},
        'pro_max': {7: 100000},
      },
      scope: <String, num>{'district': 1, 'region': 2, 'national': 4},
    );
  }
}

class _FakeMyAds implements AdCenterMyAdsSource {
  _FakeMyAds({this.phoneValue = '998901234567', this.splashFails = false, this.clipsFail = false});

  final String phoneValue;
  final bool splashFails;
  final bool clipsFail;

  @override
  Future<String> phone() async => phoneValue;

  @override
  Future<List<SplashAdOrderView>> splashOrders() async {
    if (splashFails) throw StateError('x');
    return const [
      SplashAdOrderView(orderId: 's1', status: 'approved', days: 3, startDay: '2026-11-28', endDay: '2026-11-30', areaLevel: 'republic', amount: 90000, impressions: 12),
      SplashAdOrderView(
          orderId: 't1', status: 'pending', days: 1, startDay: '2026-11-29', endDay: '2026-11-29', areaLevel: 'republic', amount: 15000,
          placement: AdPlacementIds.homeTopTicker, text: 'Нон уйи', caption: 'Иссиқ нон'),
      SplashAdOrderView(
          orderId: 'hb1', status: 'approved', days: 3, startDay: '2026-11-27', endDay: '2026-11-29', areaLevel: 'district', amount: 60000,
          placement: AdPlacementIds.homeBanner, text: 'Иссиқ нон', hasVideo: true),
    ];
  }

  @override
  Future<List<TvClip>> ownClips(String phone) async {
    if (clipsFail) throw StateError('x');
    return [
      _clip('h1', tier: 'premium', createdAt: DateTime.utc(2026, 11, 27), expiresAt: DateTime.utc(2026, 12, 4)),
      _clip('b1', tier: 'basic', createdAt: DateTime.utc(2026, 11, 26), expiresAt: DateTime.utc(2026, 11, 27)),
      _clip('org', category: 'product', tier: ''),
      // Банер видеоси — банер қаторида, алоҳида эмас.
      _clip('hb_hb1', tier: 'basic', createdAt: DateTime.utc(2026, 11, 27), expiresAt: DateTime.utc(2026, 11, 30)),
    ];
  }
}

/// Кирмаган фойдаланувчи: сервер UNAUTHENTICATED (эга 2026-11-29, аудит №15).
class _GuestPrices extends _FakePrices {
  @override
  Future<SplashAdPurchaseInfo> splashInfo(String placement) async => throw const SplashAdPurchaseError('UNAUTHENTICATED');
}

void main() {
  testWidgets('кирмаган фойдаланувчи — «Нархни кўриш учун рўйхатдан ўтинг» (splash ва тепа банер), AVAGram нархи кўринади', (t) async {
    await t.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
      home: AdCenterScreen(initial: AdPlacementKind.homeTopTicker, prices: _GuestPrices(), onOpen: (_) {}),
    ));
    await t.pumpAndSettle();
    for (final k in [AdPlacementKind.splash, AdPlacementKind.homeTopTicker, AdPlacementKind.homeBanner]) {
      expect(t.widget<Text>(find.byKey(AdCenterScreen.priceKey(k))).data, 'adc_price_need_login', reason: k.name);
    }
    expect(t.widget<Text>(find.byKey(AdCenterScreen.priceKey(AdPlacementKind.avagram))).data, isNot('adc_price_need_login'));
  });

  test('push: «splash_ads_my» → «Менинг рекламаларим»; модератор хабари (news) — йўқ (эга 2026-11-29, аудит №13)', () {
    expect(PushNavigation.opensMyAds({'screen': 'splash_ads_my', 'type': 'splash_ad_approved'}), isTrue);
    expect(PushNavigation.opensMyAds({'screen': 'splash_ads_my', 'type': 'splash_ad_auto_rejected'}), isTrue);
    expect(PushNavigation.opensMyAds({'screen': 'news', 'type': 'splash_ad_moderation'}), isFalse);
    expect(PushNavigation.opensMyAds(const {}), isFalse);
  });

  group('Нарх «...дан» — манба оқимлари билан бир хил формула', () {
    test('splash: энг арзон кунлик нарх; ёпиқ/тарифсиз — null', () {
      expect(adCenterSplashFrom(const SplashAdPurchaseInfo(available: true, perDay: {'district': 20000, 'region': 60000, 'republic': 150000})), 20000);
      expect(adCenterSplashFrom(const SplashAdPurchaseInfo(available: false, perDay: {'district': 20000})), isNull);
      expect(adCenterSplashFrom(const SplashAdPurchaseInfo(available: true)), isNull);
    // Эга 2026-12-01: ягона жой фақат республикага — «...дан» нархи республика нархи.
    expect(adCenterSplashFrom(const SplashAdPurchaseInfo(available: true, areaLevels: ['republic'], perDay: {'district': 20000, 'region': 60000, 'republic': 150000})), 150000);
      expect(adCenterSplashFrom(const SplashAdPurchaseInfo(available: true, perDay: {'district': 0, 'region': 5})), 5);
    });

    test('AVAGram / бош экран банери: тарифлар × муддат ичида энг арзони × туман кўпайтмаси', () {
      final p = {
        'basic': {7: 20000},
        'home': {7: 50000, 15: 45000},
      };
      expect(adCenterTvFrom(p, const {'district': 1}, TvClip.homeAdTiers), (price: 45000, days: 15));
      expect(adCenterTvFrom(p, const {'district': 2}, ['basic']), (price: 40000, days: 7));
      // Ҳужжатда йўқ тариф — сукут жадвали (TvAdService/CF билан бир хил манба).
      expect(adCenterTvFrom(const {}, const {}, ['home']), (price: tvAdTierPricingDefault['home']![7]!, days: 7));
      expect(adCenterTvFrom(const {}, const {}, ['nope']), isNull);
      expect(adCenterTvFrom(const {'basic': {7: 0}}, const {'district': 1}, ['basic']), (price: 0, days: 7));
    });
  });

  group('AdCenterScreen — олдиндан танланган жой', () {
    Future<List<AdPlacementKind>> open(WidgetTester t, AdPlacementKind? initial, {AdCenterPriceSource? prices}) async {
      final opened = <AdPlacementKind>[];
      await t.binding.setSurfaceSize(const Size(400, 1000));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(MaterialApp(
        home: AdCenterScreen(
          initial: initial,
          prices: prices ?? _FakePrices(splash: const SplashAdPurchaseInfo(available: true, perDay: {'district': 20000})),
          onOpen: opened.add,
          onMyAds: () {},
        ),
      ));
      await t.pumpAndSettle();
      return opened;
    }

    bool selected(WidgetTester t, AdPlacementKind k) {
      final tile = find.byKey(AdCenterScreen.tileKey(k));
      return find.descendant(of: tile, matching: find.byIcon(Icons.radio_button_checked_rounded)).evaluate().isNotEmpty;
    }

    for (final k in AdPlacementKind.values) {
      testWidgets('кириш нуқтаси ${k.name}: «Сиз танлаган жой» + фақат шу жой ажратилган; «Давом этиш» — шу оқим', (t) async {
        final opened = await open(t, k);
        expect(find.byKey(AdCenterScreen.selectedBannerKey), findsOneWidget);
        for (final o in AdPlacementKind.values) {
          expect(selected(t, o), o == k, reason: '${o.name} танланганми');
        }
        await t.tap(find.byKey(AdCenterScreen.continueKey));
        expect(opened, [k]);
      });
    }

    testWidgets('тўрт жой ва уларнинг чизмаси; бошқасини танласа — ўша ажралади', (t) async {
      final opened = await open(t, AdPlacementKind.homeBanner);
      for (final k in AdPlacementKind.values) {
        expect(find.byKey(AdCenterScreen.tileKey(k)), findsOneWidget);
        expect(find.byKey(ValueKey('adc-preview-${k.name}')), findsOneWidget);
        expect(find.text(k.nameKey), findsWidgets);
      }
      await t.ensureVisible(find.byKey(AdCenterScreen.tileKey(AdPlacementKind.avagram)));
      await t.pumpAndSettle();
      await t.tap(find.byKey(AdCenterScreen.tileKey(AdPlacementKind.avagram)));
      await t.pump();
      expect(selected(t, AdPlacementKind.avagram), isTrue);
      expect(selected(t, AdPlacementKind.homeBanner), isFalse);
      await t.tap(find.byKey(AdCenterScreen.continueKey));
      expect(opened, [AdPlacementKind.avagram]);
    });

    testWidgets('жойсиз очилса — тугма ўчиқ, банер йўқ', (t) async {
      await open(t, null);
      expect(find.byKey(AdCenterScreen.selectedBannerKey), findsNothing);
      expect(t.widget<FilledButton>(find.byKey(AdCenterScreen.continueKey)).onPressed, isNull);
    });

    testWidgets('нархлар: splash/тепа банер ҳар бири ўз жойи бўйича сўралади; ёпиқ — «ёпиқ»; хато — «тўловдан олдин»', (t) async {
      final src = _FakePrices(
        splash: const SplashAdPurchaseInfo(available: true, perDay: {'district': 20000}),
        ticker: const SplashAdPurchaseInfo(available: false),
        banner: const SplashAdPurchaseInfo(available: true, perDay: {'district': 30000}),
        failTv: true,
      );
      await open(t, AdPlacementKind.splash, prices: src);
      // Эга 2026-11-29: бош экран банери ҳам шу харид тизимида — ўз жойи бўйича сўралади.
      expect(src.asked, unorderedEquals([AdPlacementIds.splash, AdPlacementIds.homeTopTicker, AdPlacementIds.homeBanner]));
      Text price(AdPlacementKind k) => t.widget<Text>(find.byKey(AdCenterScreen.priceKey(k)));
      expect(price(AdPlacementKind.splash).data, 'adc_price_per_day');
      expect(price(AdPlacementKind.homeTopTicker).data, 'adc_price_closed');
      expect(price(AdPlacementKind.homeBanner).data, 'adc_price_per_day', reason: 'кунлик тариф (эга 2026-11-29 «а»)');
      expect(price(AdPlacementKind.avagram).data, 'adc_price_unknown');
    });
  });

  group('«Менинг рекламаларим» — барча жойлар бирга, жой номи билан', () {
    test('бирлаштириш: splash / тепа банер / бош экран банери (буюртма) / клиплар = AVAGram; банер видеоси ва органик йўқ', () {
      final now = DateTime.utc(2026, 11, 29, 6);
      final rows = adCenterMergeMyAds(
        [
          const SplashAdOrderView(orderId: 's1', status: 'approved', days: 3, startDay: '2026-11-28', endDay: '2026-11-30', areaLevel: 'republic'),
          const SplashAdOrderView(orderId: 't1', status: 'pending', days: 1, startDay: '2026-11-29', endDay: '2026-11-29', areaLevel: 'republic', placement: AdPlacementIds.homeTopTicker),
          const SplashAdOrderView(orderId: 'hb1', status: 'approved', days: 3, startDay: '2026-11-27', endDay: '2026-11-29', areaLevel: 'district', placement: AdPlacementIds.homeBanner),
        ],
        [
          _clip('h1', tier: 'premium', createdAt: DateTime.utc(2026, 11, 27), expiresAt: DateTime.utc(2026, 12, 4)),
          _clip('b1', tier: 'basic', createdAt: DateTime.utc(2026, 11, 26), expiresAt: DateTime.utc(2026, 11, 27)),
          _clip('org', category: 'product', tier: ''),
          _clip('hb_hb1', tier: 'basic', createdAt: DateTime.utc(2026, 11, 27)),
        ],
        now,
      );
      expect(rows.map((r) => r.id), ['splash_t1', 'splash_s1', 'clip_h1', 'splash_hb1', 'clip_b1'], reason: 'санаси янгиси юқорида');
      expect(rows.map((r) => r.placement),
          [AdPlacementKind.homeTopTicker, AdPlacementKind.splash, AdPlacementKind.avagram, AdPlacementKind.homeBanner, AdPlacementKind.avagram]);
      expect(rows.map((r) => r.status), ['pending', 'active', 'active', 'active', 'ended']);
    });

    test('клип ҳолати: блок — рад, pending — модерацияда, expired/муддат ўтган — тугаган', () {
      final now = DateTime.utc(2026, 11, 29);
      expect(adCenterClipStatus(_clip('a', status: 'blocked'), now), 'rejected');
      expect(adCenterClipStatus(_clip('a', status: 'pending'), now), 'pending');
      expect(adCenterClipStatus(_clip('a', status: 'expired'), now), 'ended');
      expect(adCenterClipStatus(_clip('a', expiresAt: now), now), 'ended', reason: 'чегара: айни тугаш вақти');
      expect(adCenterClipStatus(_clip('a', expiresAt: now.add(const Duration(seconds: 1))), now), 'active');
    });

    testWidgets('экран: ҳар қаторда жой номи; бир манба йиқилса — қолгани + «айрим юкланмади»', (t) async {
      await t.binding.setSurfaceSize(const Size(400, 1000));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(MaterialApp(home: AdCenterMyAdsScreen(source: _FakeMyAds(), now: () => DateTime.utc(2026, 11, 29, 6))));
      await t.pumpAndSettle();
      for (final id in ['splash_s1', 'splash_t1', 'splash_hb1', 'clip_h1', 'clip_b1']) {
        expect(find.byKey(AdCenterMyAdsScreen.rowKey(id)), findsOneWidget, reason: id);
        expect(find.byKey(ValueKey('adc-my-place-$id')), findsOneWidget);
      }
      expect(find.text('adc_ticker_name'), findsOneWidget);
      expect(find.text('adc_home_name'), findsOneWidget);
      expect(find.text('adc_avagram_name'), findsNWidgets(2));
      expect(find.text('adc_splash_name'), findsOneWidget);
      expect(find.byKey(AdCenterMyAdsScreen.rowKey('clip_org')), findsNothing);
      expect(find.byKey(AdCenterMyAdsScreen.rowKey('clip_hb_hb1')), findsNothing, reason: 'банер видеоси алоҳида қатор эмас');
      expect(find.byKey(AdCenterMyAdsScreen.partialKey), findsNothing);

      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(MaterialApp(home: AdCenterMyAdsScreen(source: _FakeMyAds(clipsFail: true))));
      await t.pumpAndSettle();
      expect(find.byKey(AdCenterMyAdsScreen.partialKey), findsOneWidget);
      expect(find.byKey(AdCenterMyAdsScreen.rowKey('splash_s1')), findsOneWidget);

      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(MaterialApp(home: AdCenterMyAdsScreen(source: _FakeMyAds(splashFails: true))));
      await t.pumpAndSettle();
      expect(find.byKey(AdCenterMyAdsScreen.partialKey), findsOneWidget);
      expect(find.byKey(AdCenterMyAdsScreen.rowKey('clip_h1')), findsOneWidget);
    });

    testWidgets('кирмаган — рўйхатдан ўтиш матни, сўров йўқ', (t) async {
      await t.pumpWidget(MaterialApp(home: AdCenterMyAdsScreen(source: _FakeMyAds(phoneValue: ''))));
      await t.pumpAndSettle();
      expect(find.textContaining('Реклама бериш учун'), findsOneWidget);
    });
  });

  group('Бош экран каруселлари — пуллик банерлар (эга 2026-11-29), тақсимлаш, 4-карусел', () {
    final wideStart = DateTime.now().subtract(const Duration(days: 1));
    final wideEnd = DateTime.now().add(const Duration(days: 1));
    HomeBannerPaidAd banner(String id, {int weight = 1}) =>
        HomeBannerPaidAd(id: id, imageUrl: 'https://x/$id.jpg', weight: weight, startAt: wideStart, endAt: wideEnd);
    List<HomeBannerPaidAd> ads(int n) => [for (var i = 0; i < n; i++) banner('a$i')];

    test('тўртала карусел доим (эга 2026-11-29 «ҳа»): 0, 1, 3, 4, 40 банер — 4 та рўйхат', () {
      for (final n in [0, 1, 3, 4, 40]) {
        expect(homeAdDistribution(ads(n)).keys, unorderedEquals(HomeAdPlacement.values), reason: '$n');
      }
      // 3 банер — 4-карусел бўш (намуна расмлар).
      expect(homeAdDistribution(ads(3))[HomeAdPlacement.beforeServices], isEmpty);
    });

    test('1–2 банер (эга 2026-11-29 «ок»): такрор йўқ — ҳар банер битта каруселда, қолгани намуна (бўш)', () {
      final one = homeAdDistribution(ads(1));
      expect(one.keys, unorderedEquals(HomeAdPlacement.values));
      expect(one[HomeAdPlacement.markets]!.map((c) => c.id), ['a0']);
      expect(one[HomeAdPlacement.services], isEmpty);
      expect(one[HomeAdPlacement.transport], isEmpty);
      final two = homeAdDistribution(ads(2));
      expect(two[HomeAdPlacement.markets]!.map((c) => c.id), ['a0']);
      expect(two[HomeAdPlacement.services]!.map((c) => c.id), ['a1']);
      expect(two[HomeAdPlacement.transport], isEmpty);
      // Кўпроқ тўлаган — биринчи каруселда.
      final w = homeAdDistribution([banner('h', weight: 20000), banner('max', weight: 60000)]);
      expect(w[HomeAdPlacement.markets]!.map((c) => c.id), ['max']);
      expect(homeAdDistribution(const []).values.every((l) => l.isEmpty), isTrue);
      expect(homeAdDistribution(ads(2))[HomeAdPlacement.beforeServices], isEmpty);
    });

    testWidgets('бўш рўйхатли карусел — намуна расмлар (1 банер: 2 та карусел шундай)', (t) async {
      final d = homeAdDistribution(ads(1));
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          // Карусел баландлиги экран энидан (2,8:1) — бош саҳифа каби айлантириладиган.
          body: SingleChildScrollView(child: Column(children: [
            for (final p in [HomeAdPlacement.markets, HomeAdPlacement.services, HomeAdPlacement.transport])
              HomeAdCarousel(
                placement: p,
                slides: [for (final c in d[p]!) HomeAdSlide.fromBanner(c)],
                onOpen: (_) {},
                onAdvertise: () {},
              ),
          ])),
        ),
      ));
      await t.pump();
      expect(find.byKey(const ValueKey('home_ad_placeholder')), findsNWidgets(2));
      expect(find.byKey(const ValueKey('home_ad_slide_a0')), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    test('3 ва 4 банер → доим 4 карусел: ҳар карусел бошқа банер, бир вақтда такрор йўқ', () {
      for (final n in [3, 4]) {
        final d = homeAdDistribution(ads(n));
        expect(d.length, 4);
        final all = [for (final l in d.values) ...l.map((c) => c.id)];
        expect(all.toSet().length, all.length, reason: 'бирорта банер икки каруселда йўқ ($n)');
        expect(all.toSet(), {for (var i = 0; i < n; i++) 'a$i'});
      }
    });

    test('кўп банер (чеклов йўқ): 37 таси ҳам — ҳаммаси айланади, такрорсиз, тақсимот текис', () {
      final d = homeAdDistribution(ads(37));
      final all = [for (final l in d.values) ...l.map((c) => c.id)];
      expect(all.toSet().length, 37);
      expect(all.length, 37, reason: 'бир хил оғирликда ҳар бири бир марта');
      final sizes = d.values.map((l) => l.length).toList()..sort();
      expect(sizes.last - sizes.first, lessThanOrEqualTo(1));
    });

    test('оғирлик = тўлов (бир туманга кунлик): кўп тўлаган камроқ қўшни билан бўлишади; 0/манфий — 1', () {
      final list = [banner('max', weight: 3), ...ads(8)];
      final d = homeAdDistribution(list);
      final bucket = d.values.firstWhere((l) => l.any((c) => c.id == 'max'));
      final others = d.values.where((l) => !l.any((c) => c.id == 'max')).map((l) => l.length);
      expect(bucket.length, lessThan(others.reduce((a, b) => a > b ? a : b)));
      expect(homeAdWeight(banner('x', weight: 20000)), 20000);
      expect(homeAdWeight(banner('x', weight: 0)), 1);
    });

    test('карусел ичидаги кетма-кетлик: кўп тўлаган кўпроқ, кетма-кет (айлана ҳам) бир хил йўқ; катта сумма — тез', () {
      final seq = homeAdWeightedSequence([banner('p', weight: 3), banner('h1'), banner('h2'), banner('h3')]);
      for (var i = 0; i < seq.length; i++) {
        expect(seq[i].id, isNot(seq[(i + 1) % seq.length].id), reason: 'i=$i');
      }
      expect(seq.where((c) => c.id == 'p').length, greaterThan(1));
      expect(seq.where((c) => c.id == 'h1').length, 1);
      expect(homeAdWeightedSequence([banner('solo', weight: 5)]).map((c) => c.id), ['solo']);
      // Сўмдаги оғирликлар (60 000 : 20 000) — ЭКУБ билан 3 : 1, 100 қадамдан ошмайди.
      final big = homeAdWeightedSequence([banner('a', weight: 60000), banner('b', weight: 20000)]);
      expect(big.length, lessThanOrEqualTo(100));
      // Икки банерда кетма-кет такрор йўқ (карусел «турғун» кўринмасин) — иккаласи ҳам чиқади.
      expect(big.map((c) => c.id).toSet(), {'a', 'b'});
    });

    test('юклагич: банерлар; хато — аввалги рўйхат қолади; loaded ҳар ҳолда true', () async {
      var fail = false;
      final feed = HomeAdCarouselFeed(load: () async {
        if (fail) throw StateError('offline');
        return [banner('a'), banner('b')];
      });
      await feed.refresh();
      expect(feed.ads.value.map((c) => c.id), ['a', 'b']);
      expect(feed.loaded.value, isTrue);
      fail = true;
      await feed.refresh();
      expect(feed.ads.value.map((c) => c.id), ['a', 'b']);
      feed.dispose();
    });

    test('HomeBannerPaidAd: вақт ойнаси ва ҳудуд (positive / negative / boundary), видео фақат фаол бўлса', () {
      final now = DateTime(2026, 11, 29, 12);
      final b = HomeBannerPaidAd(
          id: 'x', imageUrl: 'u', startAt: now, endAt: now.add(const Duration(days: 1)), districts: const ['gurlan']);
      expect(b.isEligible(now, 'gurlan', 'xorazm'), isTrue, reason: 'бошланиш — киради');
      expect(b.isEligible(now.add(const Duration(days: 1)), 'gurlan', 'xorazm'), isFalse, reason: 'тугаш — кирмайди');
      expect(b.isEligible(now, 'urganch', 'xorazm'), isFalse);
      final r = HomeBannerPaidAd(id: 'r', imageUrl: 'u', startAt: now, endAt: now.add(const Duration(days: 1)), regionIds: const ['xorazm']);
      expect(r.isEligible(now, 'urganch', 'xorazm'), isTrue);
      expect(const HomeBannerPaidAd(id: 'v', imageUrl: 'u', videoClipId: 'hb_1').hasVideo, isFalse, reason: 'ҳали scheduled');
      expect(const HomeBannerPaidAd(id: 'v', imageUrl: 'u', videoClipId: 'hb_1', videoActive: true).hasVideo, isTrue);
      expect(const HomeBannerPaidAd(id: 'l', imageUrl: 'u', linkUrl: 'http://x').hasLink, isFalse);
    });
  });

  group('Тепа банер — пуллик реклама айланиши', () {
    HomeTickerAd admin(String id, int priority) => HomeTickerAd(
          id: id,
          text: 'A$id',
          audience: 'all',
          durationSec: 12,
          scrollSpeed: 45,
          animationStyle: 'auto',
          fontSize: 13,
          priority: priority,
          active: true,
        );
    // Банер ҳар алмашишда вақт ойнасини текширади (эга 2026-11-29) — намуна рекламалар ҳозир фаол.
    final wideStart = DateTime.now().subtract(const Duration(days: 1));
    final wideEnd = DateTime.now().add(const Duration(days: 1));
    HomeTickerPaidAd paid(String id, {int weight = 1, String link = ''}) =>
        HomeTickerPaidAd(id: id, title: 'P$id', weight: weight, linkUrl: link, startAt: wideStart, endAt: wideEnd);

    test('пуллик йўқ — фақат админ (аввалгидек); шошилинч — олдин', () {
      final r = homeTickerRotation([admin('n', 5), admin('u', 95)], const []);
      expect(r.map((x) => x!.id), ['a_u', 'a_n']);
    });

    test('пуллик улуши ≤ 50 %, шошилинч эълон биринчи, ҳар пуллик даврда камида бир марта', () {
      final r = homeTickerRotation([admin('u', 95), admin('n1', 10), admin('n2', 0)], [paid('x'), paid('y')]);
      expect(r.first!.id, 'a_u');
      final paidCount = r.where((x) => x?.isPaid ?? false).length;
      expect(paidCount * 2, lessThanOrEqualTo(r.length));
      expect({for (final x in r) if (x?.isPaid ?? false) x!.paid!.id}, {'x', 'y'});
      for (var i = 0; i < r.length; i++) {
        expect((r[i]?.isPaid ?? false) && (r[(i + 1) % r.length]?.isPaid ?? false), isFalse, reason: 'икки пуллик кетма-кет эмас');
      }
    });

    test('админ матни йўқ — сукут матн (null) пуллик билан навбатлашади; пуллик кўп бўлса ҳаммаси чиқади', () {
      final r = homeTickerRotation(const [], [paid('a'), paid('b'), paid('c')]);
      expect(r.length, 6);
      expect([for (var i = 0; i < r.length; i += 2) r[i]], everyElement(isNull));
      expect({for (final x in r) if (x != null) x.paid!.id}, {'a', 'b', 'c'});
    });

    // Эга 2026-11-29: «кўпроқ тўлаганга фоиз нисбатида устунлик» — аввалги «кетма-кет такрорсиз» қоидаси
    // икки рекламани 50/50 қилиб қўярди; энди улуш = оғирлик / жами.
    Map<String, int> counts(List<HomeTickerPaidAd> s) {
      final m = <String, int>{};
      for (final p in s) {
        m[p.id] = (m[p.id] ?? 0) + 1;
      }
      return m;
    }

    test('ФОИЗ НИСБАТИ: 500 000 / 100 000 → 5 : 1 (аввал 1 : 1 эди)', () {
      final seq = homeTickerPaidSequence([paid('a', weight: 500000), paid('b', weight: 100000)]);
      expect(counts(seq), {'a': 5, 'b': 1});
      expect(seq.length, 6);
    });

    test('ФОИЗ НИСБАТИ: 60/20/20 → 3:1:1; 300/100/100/100 → 3:1:1:1; тенг — тенг', () {
      expect(counts(homeTickerPaidSequence([paid('big', weight: 60000), paid('s1', weight: 20000), paid('s2', weight: 20000)])),
          {'big': 3, 's1': 1, 's2': 1});
      expect(
          counts(homeTickerPaidSequence(
              [paid('a', weight: 300000), paid('b', weight: 100000), paid('c', weight: 100000), paid('d', weight: 100000)])),
          {'a': 3, 'b': 1, 'c': 1, 'd': 1});
      expect(counts(homeTickerPaidSequence([paid('x', weight: 15000), paid('y', weight: 15000)])), {'x': 1, 'y': 1});
    });

    test('ФОИЗ НИСБАТИ: чекланмаган (10:1 ҳам — аввал 5 баробар билан чекланарди); smooth — кичиги ораланади', () {
      final seq = homeTickerPaidSequence([paid('a', weight: 1000000), paid('b', weight: 100000)]);
      expect(counts(seq), {'a': 10, 'b': 1});
      final s3 = homeTickerPaidSequence([paid('a', weight: 40000), paid('b', weight: 30000), paid('c', weight: 30000)]);
      expect(counts(s3), {'a': 4, 'b': 3, 'c': 3});
      for (var i = 0; i < s3.length; i++) {
        expect(s3[i].id == s3[(i + 1) % s3.length].id && s3[i].id != 'a', isFalse, reason: 'улуши ярмидан кам — ёнма-ён эмас');
      }
    });

    test('давр 100 дан ошса — нисбат 1 % аниқликда сақланади, ҳар реклама камида 1 марта', () {
      expect(homeTickerPaidUnits([600000, 100000]), [6, 1], reason: 'ЭКУБ');
      final u = homeTickerPaidUnits([12857, 15000, 4854]);
      final total = u.reduce((a, b) => a + b);
      expect(total, lessThanOrEqualTo(101));
      expect(u.every((x) => x >= 1), isTrue);
      expect((u[1] / total - 15000 / 32711).abs(), lessThan(0.02));
      expect(homeTickerPaidUnits([1000000, 1]), [100, 1], reason: 'жуда кичиги ҳам камида 1');
    });

    test('айланиш: 15 админ + 500k/100k — пуллик улуши ≤ 50 %, пулликлар ичида АНИҚ 5 : 1, ёнма-ён пуллик йўқ', () {
      final admins = [for (var i = 0; i < 15; i++) admin('n$i', 0)];
      final r = homeTickerRotation(admins, [paid('a', weight: 500000), paid('b', weight: 100000)]);
      final paidItems = [for (final x in r) if (x?.isPaid ?? false) x!.paid!.id];
      expect(paidItems.length * 2, r.length, reason: 'роппа-роса ярми');
      expect(paidItems.where((x) => x == 'a').length, 5 * paidItems.where((x) => x == 'b').length);
      for (var i = 0; i < r.length; i++) {
        expect((r[i]?.isPaid ?? false) && (r[(i + 1) % r.length]?.isPaid ?? false), isFalse);
      }
      expect({for (final x in r) if (x != null && !x.isPaid) x.admin!.id}.length, 15, reason: 'ҳар админ матни чиқади');
    });

    testWidgets('банер ҳар алмашишда текширади: тугаган пуллик тушади, бошланган қўшилади — қайта ишга туширмасдан', (t) async {
      var now = DateTime.utc(2026, 11, 29, 6);
      final base = now;
      final ending = HomeTickerPaidAd(id: 'end', title: 'Pend', startAt: base.subtract(const Duration(hours: 1)), endAt: base.add(const Duration(seconds: 7)));
      final later = HomeTickerPaidAd(id: 'late', title: 'Plate', startAt: base.add(const Duration(seconds: 12)), endAt: base.add(const Duration(days: 1)));
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 380,
            child: HomeInfoTicker(ads: [admin('n', 0)], paidAds: [ending, later], clock: () => now),
          ),
        ),
      ));
      String shown() => [
            for (final w in t.widgetList<Text>(find.byKey(const ValueKey('home_banner_title'))))
              w.data ?? w.textSpan?.toPlainText() ?? ''
          ].join('|');
      expect(shown(), contains('An'));
      now = base.add(const Duration(seconds: 5));
      await t.pump(HomeInfoTicker.textInterval);
      await t.pumpAndSettle();
      expect(shown(), contains('Pend'), reason: 'ҳали фаол');
      now = base.add(const Duration(seconds: 10)); // «end» тугади, «late» ҳали бошланмаган
      await t.pump(HomeInfoTicker.textInterval);
      await t.pumpAndSettle();
      expect(shown(), contains('An'));
      now = base.add(const Duration(seconds: 15));
      await t.pump(HomeInfoTicker.textInterval);
      await t.pumpAndSettle();
      expect(shown(), contains('Plate'), reason: 'бошланган — қайта ишга туширмасдан чиқди');
      expect(shown(), isNot(contains('Pend')));
      now = base.add(const Duration(seconds: 20));
      await t.pump(HomeInfoTicker.textInterval);
      await t.pumpAndSettle();
      await t.pump(HomeInfoTicker.textInterval);
      await t.pumpAndSettle();
      expect(shown(), isNot(contains('Pend')), reason: 'тугагани қайтиб келмайди');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('банер: paidEligible (ҳудуд) ҳар алмашишда — ҳудуд мос келмаса пуллик чиқмайди', (t) async {
      var area = 'gurlan';
      final ad = HomeTickerPaidAd(id: 'g', title: 'Pg', startAt: wideStart, endAt: wideEnd, districts: const ['gurlan']);
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 380,
            child: HomeInfoTicker(ads: [admin('n', 0)], paidAds: [ad], paidEligible: (a, now) => a.isEligible(now, area, 'xorazm')),
          ),
        ),
      ));
      await t.pump(HomeInfoTicker.textInterval);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('home_banner_paid_label')), findsOneWidget);
      area = 'urganch';
      for (var i = 0; i < 3; i++) {
        await t.pump(HomeInfoTicker.textInterval);
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('home_banner_paid_label')), findsNothing, reason: 'бошқа ҳудуд');
      }
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('намуна (харид формаси): фақат шу реклама, алмашмайди, «Реклама» белгиси', (t) async {
      await t.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: SizedBox(width: 380, child: HomeInfoTicker.preview(ad: HomeTickerPaidAd(id: 'p', title: 'Намуна', caption: 'Изоҳ'))),
        ),
      ));
      expect(find.byKey(const ValueKey('home_banner_paid_label')), findsOneWidget);
      await t.pump(HomeInfoTicker.textInterval * 3);
      await t.pumpAndSettle();
      expect(find.textContaining('Намуна', findRichText: true), findsOneWidget);
      expect(find.byKey(const ValueKey('home_banner_caption')), findsOneWidget);
    });

    test('ҳудуд ва сана: туман/вилоят/республика; ойнадан ташқари — йўқ', () {
      final now = DateTime.utc(2026, 11, 29, 6);
      HomeTickerPaidAd ad({List<String> d = const [], List<String> r = const []}) => HomeTickerPaidAd(
          id: 'x', title: 'X', startAt: now.subtract(const Duration(hours: 1)), endAt: now.add(const Duration(days: 1)), districts: d, regionIds: r);
      expect(ad().isEligible(now, 'gurlan', 'xorazm'), isTrue);
      expect(ad(d: ['gurlan']).isEligible(now, 'gurlan', 'xorazm'), isTrue);
      expect(ad(d: ['urganch']).isEligible(now, 'gurlan', 'xorazm'), isFalse);
      expect(ad(r: ['xorazm']).isEligible(now, 'gurlan', 'xorazm'), isTrue);
      expect(ad().isEligible(now.add(const Duration(days: 2)), 'gurlan', 'xorazm'), isFalse);
      expect(const HomeTickerPaidAd(id: 'n', title: 'N').isEligible(now, '', ''), isFalse, reason: 'санасиз — йўқ');
      expect(paid('l', link: 'https://ava.uz').hasLink, isTrue);
      expect(paid('l', link: 'http://ava.uz').hasLink, isFalse);
    });

    testWidgets('банер: пуллик элементда «Реклама» белгиси; босилса ҳаволаси; «Реклама бериш →» — onCta', (t) async {
      final opened = <String>[];
      var cta = 0;
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 380,
            child: HomeInfoTicker(
              ads: const [],
              paidAds: [paid('x', link: 'https://ava.uz')],
              onOpenPaid: (a) => opened.add(a.id),
              onCta: () => cta++,
            ),
          ),
        ),
      ));
      // Биринчиси — сукут матн (админ йўқ), 5 с дан кейин пуллик.
      expect(find.byKey(const ValueKey('home_banner_paid_label')), findsNothing);
      await t.tap(find.byKey(const ValueKey('home_banner_text_tap')));
      expect(opened, isEmpty, reason: 'сукут матн босилганда ҳеч нарса');
      await t.pump(HomeInfoTicker.textInterval);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('home_banner_paid_label')), findsOneWidget);
      expect(find.textContaining('Px', findRichText: true), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('home_banner_text_tap')));
      expect(opened, ['x']);
      await t.tap(find.byKey(const ValueKey('home_banner_cta')));
      expect(cta, 1);
      await t.pumpWidget(const SizedBox());
    });
  });
}
