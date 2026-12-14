// Тезлик аудити 12-14, P1 (эга 2026-12-15 «2-тўлқин»): бозор ҳалқа сўровлари сеанс кешида — филтр/туман/чегара
// бўйича калит, қисқа TTL, LRU. Чипга қайтиш ва бозорни қайта очиш — сўровсиз.
import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/core/geo/ring_query.dart';
import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/core/utils/ttl_cache.dart';
import 'package:ava_gurlan/features/markets/data/market_listings_source.dart';
import 'package:ava_gurlan/features/markets/data/market_search.dart';
import 'package:ava_gurlan/features/markets/screens/market_screen.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_shop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'taxonomy_fixture.dart';

TvShopItem _it(String id, String market, {String category = ''}) => TvShopItem(
      id: id,
      ownerPhone: '998901111111',
      ownerName: 'Сотувчи',
      title: 'Эълон $id',
      price: 100000,
      photoUrl: '',
      kind: 'product',
      districtId: 'gurlan',
      districtLabel: 'Гурлан',
      market: market,
      category: category,
    );

/// Сохта манба: ҲАР ҳақиқий сўровни санайди (`fetcher()` яратилиши эмас).
class _CountingSource implements MarketListingSource {
  _CountingSource(this.items);
  final List<TvShopItem> items;
  final List<(MarketFilter, List<String>, Object?, int)> calls = [];
  Object? failWith;

  @override
  RingFetcher<TvShopItem> fetcher(MarketFilter filter) => (districtIds, startAfter, limit) async {
        calls.add((filter, districtIds, startAfter, limit));
        final err = failWith;
        if (err != null) throw err;
        final all = [
          for (final i in items)
            if (districtIds.contains(i.districtId) &&
                i.market == filter.market &&
                (filter.category.isEmpty || i.category == filter.category))
              i,
        ];
        final start = startAfter is int ? startAfter : 0;
        final page = all.skip(start).take(limit).toList();
        return RingFetchResult(page, start + page.length);
      };

  @override
  Future<List<String>> districtsOf(String regionId) async => regionId == 'xorazm' ? ['gurlan'] : const [];

  @override
  Future<MarketSearchPage> search(MarketSearchRequest request, {Object? startAfter}) async => MarketSearchPage.empty;
}

void main() {
  const meat = MarketFilter(market: 'meat');
  const fish = MarketFilter(market: 'meat', category: 'fish');
  final items = [
    _it('b1', 'meat', category: 'beef'),
    _it('f1', 'meat', category: 'fish'),
    _it('x1', 'farm', category: 'fruits'),
  ];

  late DateTime now;
  late TtlCache<MarketRingKey, RingFetchResult<TvShopItem>> cache;
  late _CountingSource inner;
  late CachedMarketListingSource src;

  setUp(() {
    now = DateTime(2026, 12, 15, 10);
    cache = TtlCache(ttl: CachedMarketListingSource.ttl, maxEntries: 128, clock: () => now);
    inner = _CountingSource(items);
    src = CachedMarketListingSource(inner, cache: cache);
    GeoContext.resetForTest();
    ServiceConfigHolder.resetForTest();
  });

  group('CachedMarketListingSource', () {
    test('miss → сервер; бир хил калит (филтр + туманлар + чегара) → кешдан', () async {
      final a = await src.fetcher(meat)(['gurlan'], null, 8);
      expect(inner.calls.length, 1);
      // Чип алмашса янги [fetcher] яратилади — кеш барибир шу калитни танийди.
      final b = await src.fetcher(const MarketFilter(market: 'meat'))(['gurlan'], null, 8);
      expect(inner.calls.length, 1);
      expect(identical(a, b), isTrue);
      expect(b.items.map((i) => i.id), ['b1', 'f1']);
    });

    test('калит қисмлари фарқ қилса — miss (бўлим, туманлар, чегара, бозор)', () async {
      await src.fetcher(meat)(['gurlan'], null, 8);
      await src.fetcher(fish)(['gurlan'], null, 8);
      await src.fetcher(meat)(['gurlan', 'urganch'], null, 8);
      await src.fetcher(meat)(['gurlan'], null, 20);
      await src.fetcher(const MarketFilter(market: 'farm'))(['gurlan'], null, 8);
      expect(inner.calls.length, 5);
    });

    test('TTL ўтгач — яна сервердан (чегара: TTL дан 1 с олдин ҳали кешда)', () async {
      await src.fetcher(meat)(['gurlan'], null, 8);
      now = now.add(CachedMarketListingSource.ttl - const Duration(seconds: 1));
      await src.fetcher(meat)(['gurlan'], null, 8);
      expect(inner.calls.length, 1);
      now = now.add(const Duration(seconds: 1));
      await src.fetcher(meat)(['gurlan'], null, 8);
      expect(inner.calls.length, 2);
    });

    test('курсорли (кейинги) саҳифалар кешланмайди', () async {
      await src.fetcher(meat)(['gurlan'], 1, 8);
      await src.fetcher(meat)(['gurlan'], 1, 8);
      expect(inner.calls.length, 2);
    });

    test('хато кешланмайди', () async {
      inner.failWith = StateError('tarmoq');
      await expectLater(src.fetcher(meat)(['gurlan'], null, 8), throwsStateError);
      inner.failWith = null;
      final r = await src.fetcher(meat)(['gurlan'], null, 8);
      expect(r.items, isNotEmpty);
      expect(inner.calls.length, 2);
    });

    test('маҳсулот қўшилгач invalidateMarket — фақат шу бозор қайта ўқилади', () async {
      await src.fetcher(meat)(['gurlan'], null, 8);
      await src.fetcher(const MarketFilter(market: 'farm'))(['gurlan'], null, 8);
      CachedMarketListingSource.invalidateMarket('meat', cache: cache);
      await src.fetcher(meat)(['gurlan'], null, 8);
      await src.fetcher(const MarketFilter(market: 'farm'))(['gurlan'], null, 8);
      expect(inner.calls.length, 3);
    });

    test('LRU: чегарадан ошса энг узоқ ишлатилмагани чиқади', () async {
      final small = TtlCache<MarketRingKey, RingFetchResult<TvShopItem>>(ttl: const Duration(minutes: 2), maxEntries: 2);
      final s = CachedMarketListingSource(inner, cache: small);
      await s.fetcher(meat)(['gurlan'], null, 8); // A
      await s.fetcher(fish)(['gurlan'], null, 8); // B
      await s.fetcher(meat)(['gurlan'], null, 8); // A — энг янги ишлатилган
      await s.fetcher(meat)(['gurlan'], null, 20); // C — B чиқади
      expect(inner.calls.length, 3);
      await s.fetcher(meat)(['gurlan'], null, 8); // A ҳали бор
      expect(inner.calls.length, 3);
      await s.fetcher(fish)(['gurlan'], null, 8); // B — қайта
      expect(inner.calls.length, 4);
    });
  });

  group('MarketScreen + кеш', () {
    Future<void> pump(WidgetTester tester, Widget w) async {
      tester.view.physicalSize = const Size(1100 * 2, 1600 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: w));
      await tester.pumpAndSettle();
    }

    testWidgets('чипга қайтиш ва бозорни қайта очиш — сўровсиз', (tester) async {
      Widget screen() => MarketScreen(marketId: 'meat', source: src, loadTaxonomy: () async => kTaxonomyV1);
      await pump(tester, screen());
      expect(find.byKey(const ValueKey('market_card_b1')), findsOneWidget);
      final first = inner.calls.length;
      expect(first, greaterThan(0));

      await tester.tap(find.byKey(const ValueKey('market_cat_fish')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('market_card_b1')), findsNothing);
      expect(find.byKey(const ValueKey('market_card_f1')), findsOneWidget);
      final afterFish = inner.calls.length;
      expect(afterFish, greaterThan(first), reason: 'янги чип — биринчи марта сервердан');

      await tester.tap(find.byKey(const ValueKey('market_cat_all')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('market_card_b1')), findsOneWidget);
      expect(inner.calls.length, afterFish, reason: '«Барчаси»га қайтиш — кешдан');

      await pump(tester, const SizedBox());
      await pump(tester, screen());
      expect(find.byKey(const ValueKey('market_card_b1')), findsOneWidget);
      expect(inner.calls.length, afterFish, reason: 'TTL ичида қайта очилиш — кешдан');
    });
  });
}
