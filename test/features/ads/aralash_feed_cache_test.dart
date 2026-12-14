// Тезлик аудити 12-14, P0-7 (эга 2026-12-15 «2-тўлқин»): Аралаш манбалари сеанс кешида — TTL ичида қайта очилиш
// сўровсиз; рўйхат фильтри ёзиш тўхтагач (200 мс).
import 'dart:async';

import 'package:ava_gurlan/core/geo/geo_context.dart';
import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/core/theme/app_theme.dart';
import 'package:ava_gurlan/features/ads/models/ad_model.dart';
import 'package:ava_gurlan/features/ads/repositories/ads_repository.dart';
import 'package:ava_gurlan/features/ads/screens/cheap_products_screen.dart';
import 'package:ava_gurlan/features/ads/utils/aralash_feed_cache.dart';
import 'package:ava_gurlan/features/home/home_strip_mix.dart' show HomeShopFeed;
import 'package:ava_gurlan/features/tv_market/models/tv_shop.dart';
import 'package:ava_gurlan/features/wholesale/models/wholesale_product.dart';
import 'package:ava_gurlan/models/platform_product.dart';
import 'package:ava_gurlan/models/realty_listing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Эълонлар оқими — бўш (Firestore'сиз).
class _FakeAds implements AdsRepository {
  @override
  Stream<List<AdModel>> searchScoped(String query, GeoScope scope) => Stream.value(const <AdModel>[]);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final calls = <String, int>{};
  int total() => calls.values.fold(0, (a, b) => a + b);

  Future<Object> loader(String key) async {
    calls[key] = (calls[key] ?? 0) + 1;
    if (key == AralashFeedCache.platform) {
      return const <PlatformProduct>[
        PlatformProduct(id: 'p1', name: 'olma', price: 1000),
        PlatformProduct(id: 'p2', name: 'nok', price: 2000),
      ];
    }
    if (key == AralashFeedCache.shop) return const <TvShopItem>[];
    if (key == AralashFeedCache.china || key == AralashFeedCache.ulgurji) return const <WholesaleProduct>[];
    return const <RealtyListing>[];
  }

  setUp(() {
    calls.clear();
    AralashFeedCache.debugReset();
    AralashFeedCache.debugLoader = loader;
    HomeShopFeed.debugReset();
    GeoContext.resetForTest();
    ServiceConfigHolder.resetForTest();
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(AralashFeedCache.debugReset);

  group('AralashFeedCache', () {
    test('TTL ичида иккинчи юклаш — сўровсиз; TTL ўтгач — яна сервердан', () async {
      var now = DateTime(2026, 12, 15, 10);
      AralashFeedCache.debugClock = () => now;
      final a = await AralashFeedCache.load<List<PlatformProduct>>(AralashFeedCache.platform, () => throw 'ишлатилмайди');
      final b = await AralashFeedCache.load<List<PlatformProduct>>(AralashFeedCache.platform, () => throw 'ишлатилмайди');
      expect(identical(a, b), isTrue);
      expect(calls[AralashFeedCache.platform], 1);
      expect(AralashFeedCache.peek<List<PlatformProduct>>(AralashFeedCache.platform), same(a));

      // Чегара: TTL дан бир сония олдин — ҳали кешда; TTL — эскирган.
      now = now.add(AralashFeedCache.ttl - const Duration(seconds: 1));
      await AralashFeedCache.load<List<PlatformProduct>>(AralashFeedCache.platform, () => throw '');
      expect(calls[AralashFeedCache.platform], 1);
      now = now.add(const Duration(seconds: 1));
      expect(AralashFeedCache.peek<List<PlatformProduct>>(AralashFeedCache.platform), isNull);
      await AralashFeedCache.load<List<PlatformProduct>>(AralashFeedCache.platform, () => throw '');
      expect(calls[AralashFeedCache.platform], 2);
    });

    test('бир вақтдаги иккита юклаш — битта сўров; хато кешланмайди', () async {
      AralashFeedCache.debugLoader = null;
      var n = 0;
      final gate = Completer<List<int>>();
      Future<List<int>> slow() {
        n++;
        return gate.future;
      }

      final f1 = AralashFeedCache.load('x', slow);
      final f2 = AralashFeedCache.load('x', slow);
      gate.complete([1]);
      expect(await f1, [1]);
      expect(await f2, [1]);
      expect(n, 1);

      var failN = 0;
      Future<List<int>> fail() async {
        failN++;
        throw StateError('tarmoq');
      }

      await expectLater(AralashFeedCache.load('y', fail), throwsStateError);
      await expectLater(AralashFeedCache.load('y', fail), throwsStateError);
      expect(failN, 2, reason: 'хато кешга ёзилмайди — кейинги очилиш қайта уринади');
    });

    test('invalidate: маҳсулот қўшилгач шу манба қайта ўқилади, бошқалари — йўқ', () async {
      await AralashFeedCache.load<Object>(AralashFeedCache.shop, () => throw '');
      await AralashFeedCache.load<Object>(AralashFeedCache.platform, () => throw '');
      AralashFeedCache.invalidate(AralashFeedCache.shop);
      await AralashFeedCache.load<Object>(AralashFeedCache.shop, () => throw '');
      await AralashFeedCache.load<Object>(AralashFeedCache.platform, () => throw '');
      expect(calls[AralashFeedCache.shop], 2);
      expect(calls[AralashFeedCache.platform], 1);
    });
  });

  group('CheapProductsScreen', () {
    Future<void> open(WidgetTester tester) async {
      // Телефон ўлчами (тор экран — бозор тўрининг одатий катаклари).
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final prev = FlutterError.onError;
      FlutterError.onError = (d) {
        if (d.exceptionAsString().contains('overflowed by')) return; // Ahem шрифти артефакти (aralash_other_market_nav_test)
        prev?.call(d);
      };
      addTearDown(() => FlutterError.onError = prev);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Provider<AdsRepository>.value(value: _FakeAds(), child: const CheapProductsScreen()),
      ));
    }

    Future<void> close(WidgetTester tester) => tester.pumpWidget(const SizedBox());

    testWidgets('иккинчи очилиш TTL ичида — 0 сўров, рўйхат биринчи кадрдаёқ', (tester) async {
      await open(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('olma'), findsOneWidget);
      expect(find.text('nok'), findsOneWidget);
      // Ҳар манба бир марта: AVA, дўкон, Хитой, Улгуржи, Уй-жой (ҳудуд бўйича).
      expect(calls.keys.toSet(), {
        AralashFeedCache.platform,
        AralashFeedCache.shop,
        AralashFeedCache.china,
        AralashFeedCache.ulgurji,
        AralashFeedCache.realty(GeoContext.scopeFor('cheap_products_home').key),
      });
      expect(total(), 5);
      await close(tester);

      await open(tester);
      // Сўровсиз, ҳатто микровазифаларсиз — биринчи кадрда.
      expect(find.text('olma'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 50));
      expect(total(), 5, reason: 'TTL ичида қайта очилиш — Firestore\'га мурожаат йўқ');
      await close(tester);
    });

    testWidgets('TTL ўтгач қайта очилиш — манбалар яна сервердан', (tester) async {
      var now = DateTime(2026, 12, 15, 10);
      AralashFeedCache.debugClock = () => now;
      await open(tester);
      await tester.pump(const Duration(milliseconds: 50));
      expect(total(), 5);
      await close(tester);
      now = now.add(AralashFeedCache.ttl);
      await open(tester);
      await tester.pump(const Duration(milliseconds: 50));
      expect(total(), 10);
      await close(tester);
    });

    testWidgets('қидирув фильтри ҳар ҳарфда эмас — ёзиш 200 мс тўхтагач', (tester) async {
      await open(tester);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('olma'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('cheap_search')), 'nok');
      await tester.pump(const Duration(milliseconds: 150));
      // Ҳали фильтрланмаган (майдондаги матн эса дарҳол кўринади).
      expect(find.text('olma'), findsOneWidget);
      expect(find.text('nok'), findsWidgets);

      // Яна ҳарф — таймер қайта бошланади.
      await tester.enterText(find.byKey(const ValueKey('cheap_search')), 'nok ');
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('olma'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 60));
      expect(find.text('olma'), findsNothing);
      expect(find.text('nok'), findsWidgets);
      // Сервер қидируви (350 мс) бошланмасдан экран ёпилади — таймерлар бекор қилинади.
      await close(tester);
      await tester.pump(const Duration(milliseconds: 400));
    });
  });
}
