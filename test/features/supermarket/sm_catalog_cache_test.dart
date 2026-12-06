// Каталог кеши экранлар орасида (эга 2026-12-04 «супермаркет йўналиши бўйича ҳар бир экран тезроқ очилсин»):
// иккинчи экран каталогни қайта ўқимайди; бир вақтдаги юклашлар битта сўров; эскирган кеш — дарҳол кўрсатилади ва
// орқа фонда янгиланади; жуда эски / пастга тортиб янгилаш — тўлиқ юклаш; бошқа API нусхаси кешни бўлишмайди.
import 'dart:async';

import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart';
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

/// Рухсат жавобини тест бошқарадиган сохта API: [gate] бўлса — шу Completer кутилади.
class _GatedAccessApi extends FakeSupermarketApi {
  Completer<SmAccess>? gate;

  @override
  Future<SmAccess> getAccess({String? districtId, bool withDates = false}) async {
    final g = gate;
    if (g == null) return super.getAccess(districtId: districtId, withDates: withDates);
    accessDistricts.add(districtId);
    accessWithDates.add(withDates);
    return g.future;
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

  // Аудит M1 (2026-12-07): рухсат callable'и совуқ бўлса экран 4–5 с скелетда турарди.
  group('рухсат: эски қиймат билан дарҳол чизиш', () {
    const fresh = SmAccess(allowed: true, feePercent: 7);

    test('муддати ўтган (6 дақ) рухсат — load() callable жавобини кутмайди; янгиси келгач қўлланади', () async {
      final api = _GatedAccessApi();
      await SupermarketController(api: api).load(); // рухсат кешга тушди (fixture, 11 %)
      SupermarketAccessCache.setAtForTest(DateTime.now().subtract(const Duration(minutes: 6)));
      api.gate = Completer<SmAccess>();
      final c = SupermarketController(api: api);
      await c.load().timeout(const Duration(seconds: 2));
      expect(c.loading, isFalse);
      expect(c.offers, isNotEmpty, reason: 'каталог дарҳол');
      expect(c.access.feePercent, 11, reason: 'эски рухсат билан чизилди');
      api.gate!.complete(fresh);
      await pumpEventQueue();
      expect(c.access.feePercent, 7, reason: 'янги рухсат орқа фонда қўлланди');
    });

    test('рухсат кешда умуман йўқ — аввалгидек кутилади (манфий)', () async {
      final api = _GatedAccessApi()..gate = Completer<SmAccess>();
      final c = SupermarketController(api: api);
      var done = false;
      final f = c.load().then((_) => done = true);
      await pumpEventQueue();
      expect(done, isFalse, reason: 'эски қиймат йўқ — рухсатсиз чизилмайди');
      api.gate!.complete(fresh);
      await f;
      expect(c.access.feePercent, 7);
    });

    test('янги (5 дақ ичида) рухсат — callable чақирилмайди', () async {
      final api = _GatedAccessApi();
      await SupermarketController(api: api).load();
      final calls = api.accessDistricts.length;
      await SupermarketController(api: api).load();
      expect(api.accessDistricts.length, calls);
    });

    test('чегара: 30 дақиқадан эски рухсат ишлатилмайди — кутилади', () async {
      final api = _GatedAccessApi();
      await SupermarketController(api: api).load();
      SupermarketAccessCache.setAtForTest(DateTime.now().subtract(const Duration(minutes: 31)));
      api.gate = Completer<SmAccess>();
      var done = false;
      final f = SupermarketController(api: api).load().then((_) => done = true);
      await pumpEventQueue();
      expect(done, isFalse);
      api.gate!.complete(fresh);
      await f;
    });

    test('орқа фондаги рухсат хато берса — кўрсатилгани қолади', () async {
      final api = _GatedAccessApi();
      await SupermarketController(api: api).load();
      SupermarketAccessCache.setAtForTest(DateTime.now().subtract(const Duration(minutes: 6)));
      api.gate = Completer<SmAccess>();
      final c = SupermarketController(api: api);
      await c.load();
      api.gate!.completeError(Exception('offline'));
      await pumpEventQueue();
      expect(c.access.allowed, isTrue);
      expect(c.access.feePercent, 11);
    });

    test('орада расмийлаштириш рухсати олинган бўлса — орқа фондаги жавоб уни ёзиб юбормайди', () async {
      final api = _GatedAccessApi();
      await SupermarketController(api: api).load();
      SupermarketAccessCache.setAtForTest(DateTime.now().subtract(const Duration(minutes: 6)));
      final bg = api.gate = Completer<SmAccess>();
      final c = SupermarketController(api: api);
      await c.load();
      api.gate = null;
      api.access = const SmAccess(allowed: true, feePercent: 3);
      await c.refreshAccessFor('urganch');
      expect(c.access.feePercent, 3);
      bg.complete(fresh);
      await pumpEventQueue();
      expect(c.access.feePercent, 3, reason: 'туман рухсати сақланди');
    });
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
