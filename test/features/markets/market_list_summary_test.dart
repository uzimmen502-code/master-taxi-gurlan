// «Бозорлар» сервер рўйхати (эга 2026-12-15 «қўш»): `market_lists/{market}` тўлиқ ва янги бўлса — ҳалқа сўровлари
// ҳужжат ичида (Firestore сўрови билан бир хил натижа ва тартиб); эскирган / тўлиқ эмас / йўқ / хато — аввалги сўровлар.
import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/core/geo/ring_query.dart';
import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/core/utils/ttl_cache.dart';
import 'package:ava_gurlan/features/markets/data/market_list_summary.dart';
import 'package:ava_gurlan/features/markets/data/market_listings_source.dart';
import 'package:ava_gurlan/features/markets/data/market_search.dart';
import 'package:ava_gurlan/features/markets/screens/market_screen.dart';
import 'package:ava_gurlan/features/tv_market/models/tv_shop.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'taxonomy_fixture.dart';

const _districts = {
  'xorazm': ['gurlan', 'urganch', 'xiva'],
  'qoraqalpogiston': ['nukus', 'beruniy'],
  'toshkent_shahri': ['chilonzor'],
};

/// Сервер ёзуви шаклида (functions/market_lists.js `itemToListEntry`).
Map<String, dynamic> _raw(String id, String district, int minute,
        {String market = 'meat', String category = 'beef', bool? imported, String region = ''}) =>
    {
      'id': id,
      'title': 'Эълон $id',
      'price': 1000 + minute,
      'photoUrl': 'https://img.example/$id.jpg',
      'kind': 'product',
      'market': market,
      'category': category,
      if (imported != null) 'imported': imported,
      'districtId': district,
      'districtLabel': district,
      if (region.isNotEmpty) 'regionId': region,
      'createdAt': Timestamp.fromMillisecondsSinceEpoch(DateTime.utc(2026, 12, 1).millisecondsSinceEpoch + minute * 60000),
    };

/// Firestore'га ўхшаш манба: `status == active` (ҳаммаси), тенглик филтрлари, `districtId in`, `createdAt desc`,
/// тенг вақтда id desc; курсор — охирги ҳужжат. ҲАР сўровни санайди.
class _FakeFirestoreSource implements MarketListingSource {
  _FakeFirestoreSource(this.raws);
  final List<Map<String, dynamic>> raws;
  int calls = 0;

  @override
  RingFetcher<TvShopItem> fetcher(MarketFilter filter) => (districtIds, startAfter, limit) async {
        calls++;
        final all = [
          for (final r in raws)
            if (districtIds.contains(r['districtId']) && filter.equals.entries.every((f) => r[f.key] == f.value)) r,
        ]..sort((a, b) {
            final c = (b['createdAt'] as Timestamp).compareTo(a['createdAt'] as Timestamp);
            return c != 0 ? c : (b['id'] as String).compareTo(a['id'] as String);
          });
        final start = startAfter is String ? all.indexWhere((r) => r['id'] == startAfter) + 1 : 0;
        final page = all.skip(start).take(limit).toList();
        return RingFetchResult([for (final r in page) TvShopItem.fromMap(r['id'] as String, r)],
            page.isEmpty ? startAfter : page.last['id']);
      };

  @override
  Future<List<String>> districtsOf(String regionId) async => _districts[regionId] ?? const [];

  @override
  Future<MarketSearchPage> search(MarketSearchRequest request, {Object? startAfter}) async => MarketSearchPage.empty;
}

Map<String, dynamic> _doc(List<Map<String, dynamic>> raws, {bool complete = true, int v = 1, DateTime? verifiedAt}) => {
      'v': v,
      'market': 'meat',
      'complete': complete,
      'cap': 200,
      'count': raws.length,
      'items': raws,
      'verifiedAt': Timestamp.fromDate(verifiedAt ?? DateTime(2026, 12, 15, 10)),
    };

Future<List<(String, int)>> _drain(RingPager<TvShopItem> pager, int pageSize) async {
  final out = <(String, int)>[];
  var first = true;
  while (pager.hasMore) {
    final page = await pager.next(pageSize, firstNonEmpty: first);
    first = false;
    out.addAll(page.map((r) => (r.item.id, r.ring)));
  }
  return out;
}

void main() {
  // Сийрак гўшт бозори: 4 вилоятга сочилган, тенг вақтлар, бўлим ва «Импорт» аралаш; бошқа бозор ҳам бор.
  final raws = [
    _raw('a1', 'gurlan', 50),
    _raw('a2', 'urganch', 40, imported: true),
    _raw('a3', 'xiva', 40, category: 'fish'),
    _raw('a4', 'nukus', 60, imported: true),
    _raw('a5', 'beruniy', 10),
    _raw('a6', 'chilonzor', 70, category: 'fish', imported: false),
    _raw('a7', 'chilonzor', 70),
    _raw('a8', 'gurlan', 5, category: 'fish'),
    _raw('z1', 'gurlan', 99, market: 'farm', category: 'fruits'),
    for (var i = 0; i < 12; i++) _raw('b$i', 'nukus', 20 + i),
  ];
  final plan = buildRingPlan(userDistrictId: 'gurlan', userRegionId: 'xorazm');
  final now = DateTime(2026, 12, 15, 10, 30);

  late _FakeFirestoreSource inner;
  late TtlCache<String, MarketListSummary?> cache;
  late int loads;
  late Map<String, dynamic>? serverDoc;
  late Object? loadError;

  SummaryMarketListingSource source({DateTime? at}) => SummaryMarketListingSource(
        inner,
        cache: cache,
        clock: () => at ?? now,
        load: (market) async {
          loads++;
          final err = loadError;
          if (err != null) throw err;
          return MarketListSummary.fromMap(serverDoc);
        },
      );

  setUp(() {
    inner = _FakeFirestoreSource(raws);
    cache = TtlCache(ttl: SummaryMarketListingSource.ttl, clock: () => now);
    loads = 0;
    serverDoc = _doc([for (final r in raws) if (r['market'] == 'meat') r]);
    loadError = null;
    SummaryMarketListingSource.resetForTest();
    GeoContext.resetForTest();
    ServiceConfigHolder.resetForTest();
  });

  group('marketSummaryFetcher — Firestore сўрови билан бир хил', () {
    for (final filter in const [
      MarketFilter(market: 'meat'),
      MarketFilter(market: 'meat', category: 'fish'),
      MarketFilter(market: 'meat', importedOnly: true),
      MarketFilter(market: 'meat', category: 'beef', importedOnly: true),
    ]) {
      for (final pageSize in const [1, 3, 8, 20]) {
        test('${filter.equals} · саҳифа $pageSize: ҳалқа, тартиб ва саҳифалар айнан бир хил', () async {
          final want = await _drain(
              RingPager<TvShopItem>(plan: plan, fetch: inner.fetcher(filter), districtsOf: inner.districtsOf), pageSize);
          final summary = MarketListSummary.fromMap(serverDoc)!;
          final got = await _drain(
              RingPager<TvShopItem>(plan: plan, fetch: marketSummaryFetcher(summary, filter), districtsOf: inner.districtsOf),
              pageSize);
          expect(got, want);
          expect(want, isNotEmpty);
        });
      }
    }

    test('бир бўлак ичида курсор: тенг вақтли эълонлар такрорланмайди ва йўқолмайди', () async {
      final f = marketSummaryFetcher(MarketListSummary.fromMap(serverDoc)!, const MarketFilter(market: 'meat'));
      final p1 = await f(['chilonzor', 'nukus'], null, 1);
      final p2 = await f(['chilonzor', 'nukus'], p1.cursor, 1);
      final p3 = await f(['chilonzor', 'nukus'], p2.cursor, 1);
      expect([...p1.items, ...p2.items, ...p3.items].map((i) => i.id), ['a7', 'a6', 'a4']);
    });
  });

  group('SummaryMarketListingSource', () {
    test('янги ва тўлиқ — БАРЧА ҳалқалар ҳужжатдан, Firestore сўрови 0; ҳужжат бир марта ўқилади (кеш)', () async {
      final src = source();
      final a = await _drain(RingPager<TvShopItem>(plan: plan, fetch: src.fetcher(const MarketFilter(market: 'meat')), districtsOf: src.districtsOf), 8);
      await _drain(RingPager<TvShopItem>(plan: plan, fetch: src.fetcher(const MarketFilter(market: 'meat', category: 'fish')), districtsOf: src.districtsOf), 8);
      expect(inner.calls, 0);
      expect(loads, 1);
      expect(a.first, ('a1', 0));
      expect(a.map((e) => e.$1), containsAll(['a2', 'a3', 'a4', 'a7']));
    });

    test('эскирган (verifiedAt 2 соатдан эски) — аввалги сўровлар; чегара: 1 дақ олдин ҳали ишлатилади', () async {
      serverDoc = _doc([for (final r in raws) if (r['market'] == 'meat') r], verifiedAt: now.subtract(MarketListSummary.maxAge));
      await source().fetcher(const MarketFilter(market: 'meat'))(['gurlan'], null, 8);
      expect(inner.calls, 1);
      cache.clear();
      serverDoc = _doc([for (final r in raws) if (r['market'] == 'meat') r],
          verifiedAt: now.subtract(MarketListSummary.maxAge - const Duration(minutes: 1)));
      await source().fetcher(const MarketFilter(market: 'meat'))(['gurlan'], null, 8);
      expect(inner.calls, 1);
    });

    test('тўлиқ эмас (зич бозор) / бошқа версия / ҳужжат йўқ — аввалги сўровлар', () async {
      for (final d in [_doc(const [], complete: false), _doc(raws, v: 2), null]) {
        cache.clear();
        serverDoc = d;
        final r = await source().fetcher(const MarketFilter(market: 'meat'))(['gurlan'], null, 8);
        expect(r.items.map((i) => i.id), ['a1', 'a8']);
      }
      expect(inner.calls, 3);
    });

    test('ўқиш хатоси (рухсат йўқ) — аввалги сўровлар; хато натижа кешланмайди, кейинги экран қайта уринади', () async {
      loadError = StateError('permission-denied');
      final r = await source().fetcher(const MarketFilter(market: 'meat'))(['gurlan'], null, 8);
      expect(r.items, isNotEmpty);
      expect(inner.calls, 1);
      loadError = null;
      await source().fetcher(const MarketFilter(market: 'meat'))(['gurlan'], null, 8);
      expect([loads, inner.calls], [2, 1]);
    });

    test('эълон қўшгач (bypassMarket) — 10 дақ аввалги сўровлар, кейин яна ҳужжат', () async {
      SummaryMarketListingSource.bypassMarket('meat', now: now, cache: cache);
      await source().fetcher(const MarketFilter(market: 'meat'))(['gurlan'], null, 8);
      expect(inner.calls, 1);
      await source(at: now.add(SummaryMarketListingSource.bypassFor))
          .fetcher(const MarketFilter(market: 'meat'))(['gurlan'], null, 8);
      expect(inner.calls, 1);
    });

    test('бир пейжер бошланган манбада қолади (орада ҳужжат эскирса ҳам курсор аралашмайди)', () async {
      var t = now;
      final src = SummaryMarketListingSource(inner, cache: cache, clock: () => t, load: (_) async => MarketListSummary.fromMap(serverDoc));
      final f = src.fetcher(const MarketFilter(market: 'meat'));
      final p1 = await f(['nukus'], null, 3);
      t = now.add(const Duration(hours: 3));
      final p2 = await f(['nukus'], p1.cursor, 3);
      expect(inner.calls, 0);
      expect(p2.items.map((i) => i.id).toSet().intersection(p1.items.map((i) => i.id).toSet()), isEmpty);
    });

    test('fromMap: createdAt йўқ / id йўқ ёзув ташланади; ташқи тартиб ишончсиз бўлса ҳам createdAt desc', () {
      final s = MarketListSummary.fromMap({
        ..._doc([raws[4], raws[0]]),
        'items': [raws[4], {'id': 'x', 'title': 'вақтсиз'}, {'title': 'idсиз', 'createdAt': Timestamp.now()}, raws[0]],
      })!;
      expect(s.entries.map((e) => e.item.id), ['a1', 'a5']);
      expect(s.entries.first.item.ownerPhone, '', reason: 'телефон ҳужжатда йўқ');
    });
  });

  testWidgets('MarketScreen: сийрак бозор сервер рўйхатидан чизилади — Firestore ҳалқа сўровларисиз', (tester) async {
    tester.view.physicalSize = const Size(1100 * 2, 1600 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final src = source();
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: MarketScreen(marketId: 'meat', source: src, loadTaxonomy: () async => kTaxonomyV1, cachedItems: () => const []),
    ));
    await tester.pumpAndSettle();
    final ids = [for (final r in raws) if (r['market'] == 'meat') r['id'] as String];
    expect(ids.where((id) => find.byKey(ValueKey('market_card_$id')).evaluate().isNotEmpty), isNotEmpty);
    expect(inner.calls, 0);
    expect(loads, 1);
  });
}
