// Каталог «ўзгариш белгиси» (эга 2026-12-07, вариант A «маъқул»): СМ очилганда / қайта кўринганда фақат
// `settings/sm_catalog_version` ўқилади; белги кешдагиси билан бир хил — каталог қайта ЎҚИЛМАЙДИ (10 дақиқалик тўлиқ
// қайта ўқиш қоидаси ўрнига); фарқ қилса — қайта юкланади; ҳужжат йўқ/ўқилмаса — аввалги вақт қоидаси.
// Сақланган хавфсизлик: сават таклифлари расмийлаштиришдан олдин қайта ўқилади, пастга тортиш — тўлиқ юклаш.
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sm_fixture.dart';

/// Чақирувлар тартиби ва сават қайта ўқишлари ёзиб борилади.
class _LogApi extends FakeSupermarketApi {
  final log = <String>[];
  final byIdsCalls = <List<String>>[];

  @override
  Future<SmCatalogMark> loadCatalogMark() {
    log.add('version');
    return super.loadCatalogMark();
  }

  @override
  Future<SmCatalogData> loadCatalog({String regionId = ''}) {
    log.add('catalog');
    return super.loadCatalog(regionId: regionId);
  }

  @override
  Future<List<SmOffer>> loadOffersByIds(List<String> ids, SmTaxonomy taxonomy) {
    byIdsCalls.add(List.of(ids));
    return super.loadOffersByIds(ids, taxonomy);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SupermarketController.warmImages = false;
    SmCatalogCache.resetForTest();
    SupermarketAccessCache.resetForTest();
  });

  group('smCatalogVersionOf (соф)', () {
    test('мусбат бутун сон — белги; йўқ / 0 / манфий / каср / сатр — null', () {
      expect(smCatalogVersionOf({'version': 1765000000000}), 1765000000000);
      expect(smCatalogVersionOf({'version': 7.0}), 7);
      expect(smCatalogVersionOf(null), isNull);
      expect(smCatalogVersionOf({}), isNull);
      expect(smCatalogVersionOf({'version': 0}), isNull);
      expect(smCatalogVersionOf({'version': -3}), isNull);
      expect(smCatalogVersionOf({'version': 5.5}), isNull);
      expect(smCatalogVersionOf({'version': '5'}), isNull);
    });
  });

  group('белги бор', () {
    test('биринчи очилиш: АВВАЛ белги, КЕЙИН каталог (орадаги ўзгариш кейинги текширувда кўринади)', () async {
      final api = _LogApi()..catalogVersion = 5;
      await SupermarketController(api: api).load();
      expect(api.log, ['version', 'catalog']);
    });

    test('белги ўзгармаган — қайта очилишда ва экранга қайтганда каталог ЎҚИЛМАЙДИ: ҳар бирига 1 ўқиш', () async {
      final api = _LogApi()..catalogVersion = 5;
      final a = SupermarketController(api: api);
      await a.load();
      expect([api.catalogLoads, api.versionReads], [1, 1]);
      final b = SupermarketController(api: api);
      await b.load();
      await pumpEventQueue();
      expect([api.catalogLoads, api.versionReads], [1, 2], reason: 'кешдан чизилди, белги орқа фонда — бир хил');
      await b.refreshIfStale();
      expect([api.catalogLoads, api.versionReads], [1, 3], reason: 'экранга қайтиш = 1 ўқиш');
      expect(b.offers.length, smOffersFixture().length);
    });

    test('чегара: кеш 11 ва 31 дақиқалик бўлса ҳам белги бир хил — қайта юкланмайди (10 дақиқа қоидаси ўрнига)', () async {
      final api = _LogApi()..catalogVersion = 5;
      await SupermarketController(api: api).load();
      SmCatalogCache.setAtForTest(DateTime.now().subtract(const Duration(minutes: 11)));
      final c = SupermarketController(api: api);
      await c.load();
      await pumpEventQueue();
      expect(api.catalogLoads, 1);
      SmCatalogCache.setAtForTest(DateTime.now().subtract(const Duration(minutes: 31)));
      final d = SupermarketController(api: api);
      await d.load();
      expect(api.catalogLoads, 1, reason: '30 дақиқадан эски — скелет билан кутилади, лекин белги бир хил — каталог ўқилмайди');
      expect(d.offers, isNotEmpty);
      expect(SmCatalogCache.isFresh(d.loadedAt!), isTrue, reason: 'белги мос келди — тасдиқ вақти янгиланди');
    });

    test('охирги захира (maxAge): белги бир хил, лекин каталог 59 дақ. эски — ўқилмайди; 61 дақ. — қайта юкланади', () async {
      final api = _LogApi()..catalogVersion = 5;
      final c = SupermarketController(api: api);
      await c.load();
      final now = DateTime.now();
      SmCatalogCache.setAtForTest(now, fetched: now.subtract(SmCatalogCache.maxAge - const Duration(minutes: 1)));
      await c.refreshIfStale();
      expect(api.catalogLoads, 1, reason: 'белгини ошириш йўқолган бўлса ҳам — фақат maxAge дан кейин');
      SmCatalogCache.setAtForTest(now, fetched: now.subtract(SmCatalogCache.maxAge + const Duration(minutes: 1)));
      await c.refreshIfStale();
      expect(api.catalogLoads, 2, reason: 'trigger хатоси туфайли эски каталог абадий қолмайди');
      await c.refreshIfStale();
      expect(api.catalogLoads, 2, reason: 'янги юкланди — яна белги қоидаси');
    });

    test('белги ўзгарган — каталог қайта юкланади (экранга қайтганда жимгина ва янги очилишда)', () async {
      final api = _LogApi()..catalogVersion = 5;
      final c = SupermarketController(api: api);
      await c.load();
      final fresh = smOffersFixture().first;
      api.catalogOffers = [fresh];
      api.catalogVersion = 6;
      await c.refreshIfStale();
      expect(api.catalogLoads, 2);
      expect(c.offers.keys, [fresh.id]);
      // Янги экран: белги яна 6 — қайта юкланмайди.
      final d = SupermarketController(api: api);
      await d.load();
      await pumpEventQueue();
      expect(api.catalogLoads, 2);
      expect(d.offers.keys, [fresh.id]);
      // Белги 7 — кешдан чизилади, орқа фонда янгиланади.
      api.catalogOffers = null;
      api.catalogVersion = 7;
      final e = SupermarketController(api: api);
      await e.load();
      expect(e.offers.keys, [fresh.id], reason: 'дарҳол кешдан');
      await pumpEventQueue();
      expect(api.catalogLoads, 3);
      expect(e.offers.length, smOffersFixture().length);
    });

    test('белги ўзгармаган — сават таклифлари экранга қайтганда ўқилмайди; расмийлаштиришдаги текширув сақланган', () async {
      final api = _LogApi()..catalogVersion = 5;
      final c = SupermarketController(api: api);
      await c.load();
      c.addToCart(smOffersFixture().first.id, 1000);
      c.loadedAt = DateTime.now().subtract(const Duration(minutes: 5));
      await c.refreshIfStale();
      expect(api.byIdsCalls, isEmpty, reason: 'белги бир хил — каталог (сават ҳам) янги');
      await c.refreshCartOffers();
      expect(api.byIdsCalls, hasLength(1), reason: 'расмийлаштиришдан олдинги қайта ўқиш ўзгармаган');
    });

    test('пастга тортиб янгилаш — белги бир хил бўлса ҳам тўлиқ юклаш', () async {
      final api = _LogApi()..catalogVersion = 5;
      final c = SupermarketController(api: api);
      await c.load();
      await c.refresh();
      expect(api.catalogLoads, 2);
    });

    test('пастга тортиш орқа фондаги белги текширувига қўшилиб кетмайди', () async {
      final api = _LogApi()..catalogVersion = 5;
      final c = SupermarketController(api: api);
      await c.load();
      await Future.wait([c.refreshIfStale(), SmCatalogCache.get(api, force: true)]);
      expect(api.catalogLoads, 2);
    });
  });

  group('белги йўқ / ўқилмади — аввалги вақт қоидаси (захира)', () {
    test('ҳужжат йўқ: 10 дақиқа ичида қайта ўқилмайди, 10 дақиқадан кейин — қайта юклаш', () async {
      final api = _LogApi();
      final c = SupermarketController(api: api);
      await c.load();
      await c.refreshIfStale();
      expect(api.catalogLoads, 1);
      SmCatalogCache.setAtForTest(DateTime.now().subtract(const Duration(minutes: 11)));
      await c.refreshIfStale();
      expect(api.catalogLoads, 2);
      expect(api.versionReads, 3, reason: 'ҳар текширувда ҳужжат ўқишга уринилди');
    });

    test('ўқиш хатоси (тармоқ) — вақт қоидаси, экран бузилмайди', () async {
      final api = _LogApi()..catalogVersionError = Exception('offline');
      final c = SupermarketController(api: api);
      await c.load();
      expect([c.loadErrorKey, c.offers.isNotEmpty, api.catalogLoads], [null, true, 1]);
      await c.refreshIfStale();
      expect(api.catalogLoads, 1);
      SmCatalogCache.setAtForTest(DateTime.now().subtract(const Duration(minutes: 11)));
      await c.refreshIfStale();
      expect(api.catalogLoads, 2);
    });

    test('белги кейин пайдо бўлди (сервер чиқарилди) — бир марта қайта юклаш, кейин барқарор', () async {
      final api = _LogApi();
      final c = SupermarketController(api: api);
      await c.load();
      api.catalogVersion = 9;
      await c.refreshIfStale();
      expect(api.catalogLoads, 2, reason: 'белгисиз юкланган каталогни рақам билан тасдиқлаб бўлмайди');
      await c.refreshIfStale();
      expect(api.catalogLoads, 2);
    });

    test('белги бор эди, кейин ўқилмади (офлайн) — 10 дақиқа ичида кешдан', () async {
      final api = _LogApi()..catalogVersion = 5;
      final c = SupermarketController(api: api);
      await c.load();
      api.catalogVersionError = Exception('offline');
      await c.refreshIfStale();
      expect(api.catalogLoads, 1);
    });
  });
}
