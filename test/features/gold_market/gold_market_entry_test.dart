// «Тилла бозори» пойдевори (эга 2026-12-18): кириш дарвозаси, умумий openMarket → тилла экрани (AI market.home ҳам),
// вақтинча кириш экрани (❤ фақат тилла, қизил «+», сават йўқ), «…сўмдан» статистикаси ўқиш, ❤ бозор бўйича санаш,
// D3 — тилла Аралаш/«Яқиндаги эълонлар»/Аралаш қидирувига тушмайди, «Қаерда сотасиз?» → «Тилла» → тилла формаси.
import 'dart:async';

import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/core/geo/module_geo_policy.dart';
import 'package:ava_gurlan/features/business_map/domain/business.dart';
import 'package:ava_gurlan/features/business_map/screens/business_product_form_screen.dart';
import 'package:ava_gurlan/features/favorites/data/favorites_repository.dart';
import 'package:ava_gurlan/features/favorites/domain/favorite_ref.dart';
import 'package:ava_gurlan/features/favorites/favorites_controller.dart';
import 'package:ava_gurlan/features/favorites/widgets/favorites_top_chip.dart';
import 'package:ava_gurlan/features/gold_market/data/gold_deps.dart';
import 'package:ava_gurlan/features/gold_market/data/gold_market_stats.dart';
import 'package:ava_gurlan/features/gold_market/domain/gold_market.dart';
import 'package:ava_gurlan/features/gold_market/open_gold_market.dart';
import 'package:ava_gurlan/features/gold_market/screens/gold_market_entry_screen.dart';
import 'package:ava_gurlan/features/home/home_strip_mix.dart';
import 'package:ava_gurlan/features/markets/data/market_search.dart';
import 'package:ava_gurlan/features/markets/domain/market_taxonomy.dart';
import 'package:ava_gurlan/features/markets/open_market.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_shop.dart';
import 'package:ava_gurlan/features/tv_market/repositories/tv_shop_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

TvShopItem _item(String id, {String market = '', String status = 'active', String businessId = '', String category = ''}) =>
    TvShopItem(
      id: id,
      ownerPhone: '998901111111',
      ownerName: 'S',
      title: 'T $id',
      price: 100,
      photoUrl: 'https://x/$id.jpg',
      kind: 'product',
      districtId: 'gurlan',
      districtLabel: '',
      market: market,
      category: category,
      status: status,
      businessId: businessId,
    );

class _FavRepo implements FavoritesRepository {
  final ctrl = StreamController<List<FavoriteRef>>.broadcast();

  @override
  Stream<List<FavoriteRef>> watch(String uid) => ctrl.stream;

  @override
  Future<void> add(String uid, FavoriteRef ref) async {}

  @override
  Future<void> remove(String uid, String key) async {}

  @override
  Future<Map<String, Map<String, dynamic>?>> fetchSources(List<FavoriteRef> refs) async => const {};
}

FavoriteRef _fav(String id, String market) => FavoriteRef(collection: FavoriteCollections.tvShopItems, itemId: id, market: market);

void main() {
  group('кириш: дарвоза gold_market (сукут ёпиқ)', () {
    Future<void> run(WidgetTester t, Future<void> Function(BuildContext) open) async {
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }))));
      await open(ctx);
      await t.pump();
    }

    testWidgets('ёпиқ — экран очилмайди; очиқ — тилла кириш экрани', (t) async {
      Widget? pushed;
      final asked = <String>[];
      await run(t, (c) => openGoldMarket(c, canOpen: (id) {
            asked.add(id);
            return false;
          }, push: (s) async => pushed = s));
      expect(pushed, isNull);
      expect(asked, [kGoldModuleId]);
      await run(t, (c) => openGoldMarket(c, canOpen: (_) => true, push: (s) async => pushed = s));
      expect(pushed, isA<GoldMarketEntryScreen>());
    });

    testWidgets('умумий openMarket(\'gold\') (AI market.home, байрам) — умумий бозор экрани ЭМАС, тилла экрани', (t) async {
      Widget? pushed;
      var taxonomyLoaded = false;
      await run(
          t,
          (c) => openMarket(c, 'gold',
              canOpen: (id) => id == kGoldModuleId,
              loadTaxonomy: () async {
                taxonomyLoaded = true;
                return MarketTaxonomy.empty;
              },
              push: (s) async => pushed = s));
      expect(pushed, isA<GoldMarketEntryScreen>());
      expect(taxonomyLoaded, isFalse, reason: 'тилла учун умумий таксономия текшируви керак эмас');
    });
  });

  group('1-экран (аввал вақтинча кириш экрани)', () {
    testWidgets('10 бўлим, қизил «+» → эълон формаси, ❤ — фақат тилла, сават йўқ', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 1400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final repo = _FavRepo();
      final uid = StreamController<String>(sync: true);
      final fav = FavoritesController(repository: repo, uidStream: uid.stream)..ensureStarted();
      FavoritesController.debugInstance = fav;
      addTearDown(() => FavoritesController.debugInstance = null);
      uid.add('998901234567');
      var adds = 0;
      await t.pumpWidget(MaterialApp(
        home: GoldMarketEntryScreen(
          deps: GoldDeps(loadTaxonomy: () async => MarketTaxonomy.empty, openAdd: (_, __) async => adds++),
        ),
      ));
      await t.pumpAndSettle();
      for (final id in kGoldCategoryIds) {
        expect(find.byKey(ValueKey('gold-cat-$id')), findsOneWidget, reason: id);
      }
      // Таксономия v7 йўқ — APK калити (тестда таржима юкланмаган → калит топилмаса ID).
      expect(find.text('earrings'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('gold-add')));
      expect(adds, 1);
      expect(find.byIcon(Icons.shopping_cart_outlined), findsNothing);
      expect(find.byIcon(Icons.shopping_cart), findsNothing);

      // ❤: 3 та, шундан 2 таси тилла → «2».
      repo.ctrl.add([_fav('a', 'gold'), _fav('b', 'meat'), _fav('c', 'gold')]);
      await t.pumpAndSettle();
      expect(find.descendant(of: find.byKey(const ValueKey('gold-fav-count')), matching: find.text('2')), findsOneWidget);
      expect(fav.count, 3);
    });
  });

  group('❤ бозор бўйича санаш (D10, янги коллекция йўқ)', () {
    test('сервер рўйхати + оптимистик босишлар; бошқа бозор/бозорсиз — саналмайди', () async {
      final repo = _FavRepo();
      final uid = StreamController<String>(sync: true);
      final c = FavoritesController(repository: repo, uidStream: uid.stream)..ensureStarted();
      uid.add('998901234567');
      expect(c.countForMarket('gold'), 0);
      repo.ctrl.add([_fav('a', 'gold'), _fav('b', 'appliances'), _fav('c', '')]);
      await Future<void>.delayed(Duration.zero);
      expect(c.countForMarket('gold'), 1);
      expect(c.countForMarket('appliances'), 1);
      expect(c.countForMarket(''), 0);
      // Оптимистик қўшиш (ҳали сервер рўйхатида йўқ) — дарров саналади.
      final f = c.toggle(FavoriteRef.fromShopItem(_item('d', market: 'gold')));
      expect(c.countForMarket('gold'), 2);
      await f;
      expect(c.countForMarket('gold'), 2);
      // Олиб ташлаш.
      await c.toggle(_fav('a', 'gold'));
      expect(c.countForMarket('gold'), 1);
      // Чиқиш — 0.
      uid.add('');
      expect(c.countForMarket('gold'), 0);
      c.dispose();
    });

    testWidgets('FavoritesTopChip(market:) — фақат шу бозор; 0 бўлса яширин', (t) async {
      final repo = _FavRepo();
      final uid = StreamController<String>(sync: true);
      final c = FavoritesController(repository: repo, uidStream: uid.stream)..ensureStarted();
      uid.add('998901234567');
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Row(children: [FavoritesTopChip(controller: c, market: 'gold')]))));
      repo.ctrl.add([_fav('b', 'meat')]);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('fav_top_chip_hidden')), findsOneWidget);
      repo.ctrl.add([_fav('b', 'meat'), _fav('a', 'gold')]);
      await t.pumpAndSettle();
      expect(find.text('1'), findsOneWidget);
    });
  });

  group('«…сўмдан» статистикаси (market_stats/gold)', () {
    test('ҳужжат ўқилади; 0/бузилган — null', () {
      final s = GoldMarketStats.fromMap({
        'v': 1,
        'market': 'gold',
        'count': 12,
        'categories': {
          'earrings': {'minPrice': 4860000, 'count': 5},
          'rings': {'minPrice': 0, 'count': 2},
          'sets': {'minPrice': -5, 'count': 'x'},
          'bad': 'not a map',
        },
      });
      expect(s.count, 12);
      expect(s.minPriceOf('earrings'), 4860000);
      expect(s.categories['earrings']!.count, 5);
      expect(s.minPriceOf('rings'), isNull);
      expect(s.minPriceOf('sets'), isNull);
      expect(s.minPriceOf('pendants'), isNull);
      expect(s.categories.containsKey('bad'), isFalse);
      expect(GoldMarketStats.fromMap(null).categories, isEmpty);
      expect(GoldMarketStats.fromMap({'categories': 5}).count, 0);
    });
  });

  group('D3: тилла фақат ўз экранида', () {
    const nation = GeoScope(level: GeoLevel.nation, area: GeoArea(regionId: 'xorazm', districtId: 'gurlan'));

    test('Аралаш лентаси (fetchForMarket фильтри): тилла чиқарилади, бошқалар — аввалгидек', () {
      final out = TvShopRepository.aralashFeedItems([
        _item('g', market: 'gold'),
        _item('a', market: 'appliances'),
        _item('m'),
        TvShopItem.fromMap('np', {'title': 'no photo', 'status': 'active'}),
      ]);
      expect(out.map((i) => i.id).toList(), ['a', 'm']);
    });

    test('«Яқиндаги эълонлар»: хусусий тилла ҳам, таксономияда белгиланган бўлса ҳам — йўқ', () {
      final gold = _item('g', market: 'gold', category: 'rings');
      expect(showsInNearbyAds(gold, {'gold.rings'}), isFalse);
      expect(isNearbyPrivateItem(gold), isTrue, reason: 'хусусий сотувчи — лекин бозор фильтри устун');
      expect(showsInNearbyAds(_item('a', market: 'appliances'), const {}), isTrue, reason: 'бошқа хусусий эълон ўзгармаган');
      final extras = buildNearbyAdExtras(
        shop: [gold, _item('a', market: 'appliances')],
        realty: const [],
        categories: {'gold.rings'},
        scope: nation,
        userDistrictId: 'gurlan',
        userRegionId: 'xorazm',
        limit: 10,
      );
      expect(extras.map((e) => e.id).toList(), ['shop_a']);
    });

    test('уй Аралаш тасмаси (кешдан келган рўйхат бўлса ҳам) — тилла йўқ', () {
      final out = aralashShopItems([_item('g', market: 'gold'), _item('m', market: 'meat')],
          scope: nation, userDistrictId: 'gurlan', userRegionId: 'xorazm', limit: 10);
      expect(out.map((i) => i.id).toList(), ['m']);
    });

    test('Аралаш қидируви (барча бозорлар) — тилла йўқ; бозор экрани қидируви бозор бўйича (ўзгармаган)', () async {
      final res = await searchAllMarkets(
        'узук',
        primary: (r) async => MarketSearchPage([_item('g', market: 'gold'), _item('a', market: 'appliances')], null, hasMore: false),
        legacy: (_, __) async => const [],
      );
      expect(res.map((i) => i.id).toList(), ['a']);
      expect(MarketSearchRequest.forQuery('узук', market: 'appliances')!.equals['market'], 'appliances');
      expect(geoPolicyFor('appliances_market').mode, GeoMode.rings);
    });
  });

  testWidgets('«Қаерда сотасиз?» → «Тилла» чипи → тилла формаси; форма натижа билан ёпилади', (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    Map<String, String> n(String s) => {'uz_Cyrl': s, 'uz_Latn': s, 'ru': s};
    final tx = MarketTaxonomy.fromMap({
      'version': 7,
      'markets': {
        'appliances': {'moduleId': 'appliances_market', 'order': 2, 'names': n('Маиший'), 'categories': [{'id': 'tv', 'names': n('ТВ')}]},
        'gold': {'moduleId': 'gold_market', 'order': 70, 'names': n('Тилла'), 'categories': [{'id': 'rings', 'names': n('Узуклар')}]},
      },
    });
    var goldOpened = 0;
    bool? result;
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => TextButton(
          onPressed: () async {
            result = await Navigator.of(ctx).push<bool>(MaterialPageRoute<bool>(
              builder: (_) => BusinessProductFormScreen(
                business: Business.ownShop(ownerId: '998901111111', name: 'Дўкон', districtId: 'gurlan'),
                ownerPhone: '998901111111',
                loadTaxonomy: () async => tx,
                isModuleOpenable: (id) => id == 'gold_market' || id == 'appliances_market',
                openGoldForm: (_) async {
                  goldOpened++;
                  return true;
                },
              ),
            ));
          },
          child: const Text('open'),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('market_choice_gold')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('market_choice_gold')));
    await t.pumpAndSettle();
    expect(goldOpened, 1);
    expect(result, isTrue, reason: 'тилла сақланди — дўкон рўйхати янгиланади');
    expect(find.byType(BusinessProductFormScreen), findsNothing);
  });
}
