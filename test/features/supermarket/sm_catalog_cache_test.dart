// Каталог кеши экранлар орасида (эга 2026-12-04 «супермаркет йўналиши бўйича ҳар бир экран тезроқ очилсин»):
// иккинчи экран каталогни қайта ўқимайди; бир вақтдаги юклашлар битта сўров; эскирган кеш — дарҳол кўрсатилади ва
// орқа фонда янгиланади; жуда эски / пастга тортиб янгилаш — тўлиқ юклаш; бошқа API нусхаси кешни бўлишмайди.
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sm_fixture.dart';

/// Каталог юклашини тест тугатгунча ушлаб турадиган сохта API.
class _GatedApi extends FakeSupermarketApi {
  final gates = <Future<void>>[];

  @override
  Future<SmCatalogData> loadCatalog() async {
    if (gates.isNotEmpty) await gates.removeAt(0);
    return super.loadCatalog();
  }
}

class _FailingApi extends FakeSupermarketApi {
  bool fail = false;

  @override
  Future<SmCatalogData> loadCatalog() async {
    if (fail) {
      catalogLoads++;
      throw Exception('network');
    }
    return super.loadCatalog();
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SupermarketController.warmImages = false;
    SmCatalogCache.resetForTest();
    SupermarketAccessCache.resetForTest();
  });

  test('иккинчи экран (янги контроллер) каталогни қайта ўқимайди — кешдан', () async {
    final api = FakeSupermarketApi();
    final a = SupermarketController(api: api);
    await a.load();
    expect(api.catalogLoads, 1);
    final b = SupermarketController(api: api);
    await b.load();
    expect(api.catalogLoads, 1, reason: 'кеш янги — тармоқсиз');
    expect(b.offers.keys, a.offers.keys);
    expect(b.loading, isFalse);
    expect(b.loadErrorKey, isNull);
  });

  test('бир вақтдаги иккита юклаш — битта сўров', () async {
    final api = FakeSupermarketApi();
    await Future.wait([SupermarketController(api: api).load(), SupermarketController(api: api).load()]);
    expect(api.catalogLoads, 1);
  });

  test('эскирган кеш (2 дақиқадан эски): дарҳол кўрсатилади, кейин орқа фонда янгиланади', () async {
    final api = FakeSupermarketApi();
    await SupermarketController(api: api).load();
    SmCatalogCache.setAtForTest(DateTime.now().subtract(const Duration(minutes: 5)));
    // Сервердаги каталог ўзгарди: энди битта таклиф.
    final fresh = smOffersFixture().first;
    api.catalogOffers = [fresh];
    final c = SupermarketController(api: api);
    await c.load();
    expect(c.offers.length, smOffersFixture().length, reason: 'эски кеш — дарҳол; load() орқа фондаги янгиланишни кутмайди');
    await pumpEventQueue();
    expect(api.catalogLoads, 2, reason: 'орқа фонда қайта ўқилди');
    expect(c.offers.keys, [fresh.id]);
    expect(SmCatalogCache.isFresh(c.loadedAt!), isTrue);
  });

  test('жуда эски кеш (30 дақиқадан эски) — тўлиқ юклаш (кутилади)', () async {
    final api = FakeSupermarketApi();
    await SupermarketController(api: api).load();
    SmCatalogCache.setAtForTest(DateTime.now().subtract(const Duration(minutes: 31)));
    final c = SupermarketController(api: api);
    await c.load();
    expect(api.catalogLoads, 2);
    expect(c.offers, isNotEmpty);
  });

  test('пастга тортиб янгилаш (refresh) — кешсиз', () async {
    final api = FakeSupermarketApi();
    final c = SupermarketController(api: api);
    await c.load();
    await c.refresh();
    expect(api.catalogLoads, 2);
  });

  test('бошқа API нусхаси кешни бўлишмайди', () async {
    final a = FakeSupermarketApi();
    final b = FakeSupermarketApi();
    await SupermarketController(api: a).load();
    await SupermarketController(api: b).load();
    expect([a.catalogLoads, b.catalogLoads], [1, 1]);
  });

  test('кешсиз юклаш хатоси — хато калити; эскирган кешни янгилашда хато — кўрсатилгани қолади', () async {
    final api = _FailingApi()..fail = true;
    final c = SupermarketController(api: api);
    await c.load();
    expect(c.loadErrorKey, 'sm_err_load');
    expect(c.offers, isEmpty);

    api.fail = false;
    await SupermarketController(api: api).load();
    SmCatalogCache.setAtForTest(DateTime.now().subtract(const Duration(minutes: 5)));
    api.fail = true;
    final d = SupermarketController(api: api);
    await d.load();
    await pumpEventQueue();
    expect(d.loadErrorKey, isNull);
    expect(d.offers.length, smOffersFixture().length, reason: 'янгилаш муваффақиятсиз — эски каталог қолди');
  });

  test('орқа фондаги янгиланиш экран ёпилгандан кейин тугаса — хато йўқ', () async {
    final api = _GatedApi();
    await SupermarketController(api: api).load();
    SmCatalogCache.setAtForTest(DateTime.now().subtract(const Duration(minutes: 5)));
    final gate = Future<void>.delayed(const Duration(milliseconds: 20));
    api.gates.add(gate);
    final c = SupermarketController(api: api);
    await c.load();
    c.dispose();
    await gate;
    await pumpEventQueue();
    expect(api.catalogLoads, 2);
  });
}
