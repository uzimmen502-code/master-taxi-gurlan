// Вилоят бўйича СМ каталоги (2026-12-14, PROPOSED): аввал илова `platform_products where smGroupId > '' limit(2000)` —
// бутун республика таклифларини ўқирди, 2000 дан ортиғини ЖИМГИНА ташлаб юборарди (36/37-банд).
// Энди: (1) саҳифалаб ўқилади — 2001-чи таклиф йўқолмайди; юқори чегарага етса SM_CATALOG_TRUNCATED (жимгина эмас);
// (2) сервер калити `regionScoped` ёқиқ бўлса — фақат харидор вилояти ВА вилоятсиз ('') таклифлар ўқилади (намуна,
// AVA таклифи йўқолмайди — 26-банд); ўчиқ (сукут) — аввалги глобал сўров. Кеш доира бўйича: бошқа вилоят — қайта юклаш.
import 'dart:async';

import 'package:ava_gurlan/core/service_config_holder.dart';
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_access.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/supermarket_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sm_fixture.dart';

/// Сохта саҳифали манба: 0..n-1; ҳар сўров (after, limit) ёзилади.
class _Source {
  _Source(this.n);
  final int n;
  final calls = <(int?, int)>[];

  Future<List<int>> fetch(int? after, int limit) async {
    calls.add((after, limit));
    final start = after == null ? 0 : after + 1;
    final end = start + limit > n ? n : start + limit;
    return [for (var i = start; i < end; i++) i];
  }
}

/// Рухсат жавоби дарвоза очилгунча ушлаб турилади (эски рухсат билан чизилган ҳолатни текшириш учун).
class _GatedAccessApi extends FakeSupermarketApi {
  _GatedAccessApi(SmAccess a) : super(access: a);
  final gate = Completer<void>();

  @override
  Future<SmAccess> getAccess({String? districtId, bool withDates = false}) async {
    await gate.future;
    return super.getAccess(districtId: districtId, withDates: withDates);
  }
}

SmOffer _o(String id, String group, {String region = ''}) =>
    SmOffer(id: id, name: id, groupId: group, price: 1000, unit: 'kg', regionId: region);

/// Харидор вилоятлари аралаш каталог: вилоятсиз (намуна/AVA), Хоразм ва Тошкент ҳамкорлари.
final _mixed = [
  _o('sample_potato', 'potato'),
  _o('xo_potato', 'potato', region: 'xorazm'),
  _o('to_potato', 'potato', region: 'toshkent'),
  _o('ava_rice', 'rice'),
  _o('xo_rice', 'rice', region: 'xorazm'),
  _o('to_rice', 'rice', region: 'toshkent'),
];

Set<String> _ids(Iterable<SmOffer> l) => {for (final o in l) o.id};

Set<String> _shown(SupermarketController c) => {for (final l in c.offersByGroup.values) for (final o in l) o.id};

SmAccess _accessIn(String region) => SmAccess(
      allowed: true,
      feePercent: smAccessFixture.feePercent,
      slots: smAccessFixture.slots,
      regionId: region,
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SupermarketController.warmImages = false;
    SmCatalogCache.resetForTest();
    SupermarketAccessCache.resetForTest();
    ServiceConfigHolder.resetForTest();
    smResetCatalogTruncatedForTest();
  });

  group('smFetchAllPages (соф саҳифалаш)', () {
    test('бўш — 1 сўров; 1999 — 1 сўров (аввалгидек)', () async {
      final a = _Source(0);
      final ra = await smFetchAllPages<int>(a.fetch);
      expect([ra.docs.length, ra.truncated, a.calls], [0, false, [(null, 2000)]]);
      final b = _Source(1999);
      final rb = await smFetchAllPages<int>(b.fetch);
      expect([rb.docs.length, rb.truncated, b.calls.length], [1999, false, 1]);
    });

    test('чегара: айнан 2000 — иккинчи сўров бўш; 2001 — 2001-чи таклиф ЙЎҚОЛМАЙДИ (аввалги хато)', () async {
      final a = _Source(2000);
      final ra = await smFetchAllPages<int>(a.fetch);
      expect(ra.docs.length, 2000);
      expect(a.calls, [(null, 2000), (1999, 2000)]);
      final b = _Source(2001);
      final rb = await smFetchAllPages<int>(b.fetch);
      expect(rb.docs, List.generate(2001, (i) => i));
      expect(rb.truncated, isFalse);
      expect(b.calls, [(null, 2000), (1999, 2000)], reason: 'курсор — олдинги саҳифанинг охирги ҳужжати');
    });

    test('4500 — 3 сўров, ҳаммаси, тартиб сақланади', () async {
      final s = _Source(4500);
      final r = await smFetchAllPages<int>(s.fetch);
      expect(r.docs, List.generate(4500, (i) => i));
      expect(s.calls, [(null, 2000), (1999, 2000), (3999, 2000)]);
    });

    test('юқори чегара: айнан maxDocs — қирқилмаган; maxDocs + 1 — truncated (ортиқча ўқишсиз аниқланади)', () async {
      final a = _Source(smCatalogMaxDocs);
      final ra = await smFetchAllPages<int>(a.fetch);
      expect([ra.docs.length, ra.truncated], [smCatalogMaxDocs, false]);
      expect(a.calls.last, (smCatalogMaxDocs - 1, 1), reason: 'чегарада фақат 1 та ортиқча сўралади');
      final b = _Source(smCatalogMaxDocs + 500);
      final rb = await smFetchAllPages<int>(b.fetch);
      expect([rb.docs.length, rb.truncated], [smCatalogMaxDocs, true]);
      expect(rb.docs.last, smCatalogMaxDocs - 1);
      expect(b.calls.last, (smCatalogMaxDocs - 1, 1));
    });

    test('кичик ўлчамлар: саҳифа 3, чегара 7 — 8 та манбада 7 таси, truncated; 7 тасида — тўлиқ', () async {
      final a = _Source(8);
      final ra = await smFetchAllPages<int>(a.fetch, pageSize: 3, maxDocs: 7);
      expect([ra.docs, ra.truncated], [List.generate(7, (i) => i), true]);
      expect(a.calls, [(null, 3), (2, 3), (5, 2)]);
      final b = _Source(7);
      final rb = await smFetchAllPages<int>(b.fetch, pageSize: 3, maxDocs: 7);
      expect([rb.docs.length, rb.truncated], [7, false]);
    });

    test('SM_CATALOG_TRUNCATED: ҳар доира учун сессияда бир марта', () {
      expect(smReportCatalogTruncated(null), isTrue);
      expect(smReportCatalogTruncated(null), isFalse);
      expect(smReportCatalogTruncated('xorazm'), isTrue);
      expect(smReportCatalogTruncated(''), isTrue);
      expect(smReportCatalogTruncated('xorazm'), isFalse);
    });
  });

  group('доира ва белги (соф)', () {
    test("smCatalogOfferScopes: '' — битта глобал сўров; вилоят — шу вилоят ВА вилоятсиз ('')", () {
      expect(smCatalogOfferScopes(''), [null]);
      expect(smCatalogOfferScopes('  '), [null]);
      expect(smCatalogOfferScopes('xorazm'), ['xorazm', '']);
      expect(smCatalogOfferScopes(' xorazm '), ['xorazm', '']);
    });

    test('smCatalogMarkOf: калит фақат аниқ true; ҳужжат йўқ — (null, false)', () {
      expect(smCatalogMarkOf(null), (version: null, regionScoped: false));
      expect(smCatalogMarkOf({'version': 7}), (version: 7, regionScoped: false));
      expect(smCatalogMarkOf({'version': 7, 'regionScoped': true}), (version: 7, regionScoped: true));
      expect(smCatalogMarkOf({'regionScoped': 'true'}).regionScoped, isFalse);
      expect(smCatalogMarkOf({'regionScoped': 1}).regionScoped, isFalse);
      expect(smCatalogMarkOf({'version': 0, 'regionScoped': true}), (version: null, regionScoped: true));
    });

    test('smMergeScopedOffers: такрорсиз, аввалги глобал тартибда (гуруҳ, ID)', () {
      final merged = smMergeScopedOffers([
        [_o('xo_rice', 'rice', region: 'xorazm'), _o('xo_potato', 'potato', region: 'xorazm')],
        [_o('sample_potato', 'potato'), _o('ava_rice', 'rice'), _o('xo_rice', 'rice', region: 'xorazm')],
      ]);
      expect([for (final o in merged) o.id], ['sample_potato', 'xo_potato', 'ava_rice', 'xo_rice']);
    });
  });

  group('SmCatalogCache доираси', () {
    test('калит ўчиқ (сукут) — вилоят берилса ҳам глобал сўров (аввалги хулқ)', () async {
      final api = FakeSupermarketApi()..catalogOffers = _mixed;
      final e = await SmCatalogCache.get(api, regionId: 'xorazm');
      expect(api.catalogRegions, ['']);
      expect(e.regionId, '');
      expect(_ids(e.data.offers), _ids(_mixed));
    });

    test('калит ёқиқ — фақат харидор вилояти ва вилоятсиз таклифлар; бошқа вилоят ўқилмайди', () async {
      final api = FakeSupermarketApi()
        ..catalogOffers = _mixed
        ..regionScoped = true;
      final e = await SmCatalogCache.get(api, regionId: 'xorazm');
      expect(api.catalogRegions, ['xorazm']);
      expect(e.regionId, 'xorazm');
      expect(_ids(e.data.offers), {'sample_potato', 'xo_potato', 'ava_rice', 'xo_rice'});
    });

    test('калит ёқиқ, харидор вилояти номаълум — глобал (ҳаммаси кўринади, аввалгидек)', () async {
      final api = FakeSupermarketApi()
        ..catalogOffers = _mixed
        ..regionScoped = true;
      final e = await SmCatalogCache.get(api);
      expect([api.catalogRegions, e.regionId], [[''], '']);
    });

    test('белги бир хил: ўша вилоят — кешдан; бошқа вилоят — қайта юклаш (доира калити)', () async {
      final api = FakeSupermarketApi()
        ..catalogOffers = _mixed
        ..catalogVersion = 5
        ..regionScoped = true;
      await SmCatalogCache.get(api, regionId: 'xorazm');
      await SmCatalogCache.get(api, regionId: 'xorazm');
      expect(api.catalogLoads, 1);
      final t = await SmCatalogCache.get(api, regionId: 'toshkent');
      expect(api.catalogRegions, ['xorazm', 'toshkent']);
      expect(_ids(t.data.offers), {'sample_potato', 'to_potato', 'ava_rice', 'to_rice'});
    });

    test('калит ўчирилди (rollback, белги ўша) — вилоят кеши ташланади, глобал қайта юкланади', () async {
      final api = FakeSupermarketApi()
        ..catalogOffers = _mixed
        ..catalogVersion = 5
        ..regionScoped = true;
      await SmCatalogCache.get(api, regionId: 'xorazm');
      api.regionScoped = false;
      final e = await SmCatalogCache.get(api, regionId: 'xorazm');
      expect(api.catalogRegions, ['xorazm', '']);
      expect(e.regionId, '');
    });

    test('белги ўқилмади: охирги маълум калит ишлатилади; ҳеч маълум бўлмаса — глобал', () async {
      final api = FakeSupermarketApi()
        ..catalogOffers = _mixed
        ..regionScoped = true;
      await SmCatalogCache.get(api, regionId: 'xorazm');
      api.catalogVersionError = Exception('offline');
      await SmCatalogCache.get(api, regionId: 'xorazm');
      expect(api.catalogLoads, 1, reason: 'вақт қоидаси (freshFor), доира мос');
      await SmCatalogCache.get(api, regionId: 'toshkent');
      expect(api.catalogRegions, ['xorazm', 'toshkent'], reason: 'охирги маълум калит — ёқиқ');

      SmCatalogCache.resetForTest();
      final b = FakeSupermarketApi()
        ..catalogOffers = _mixed
        ..regionScoped = true
        ..catalogVersionError = Exception('offline');
      await SmCatalogCache.get(b, regionId: 'xorazm');
      expect(b.catalogRegions, [''], reason: 'калит ҳеч ўқилмаган — хавфсиз томон: глобал (тўлиқ)');
    });

    test('peek: глобал каталог ҳар вилоятга тўғри; вилоят каталоги — фақат ўз вилоятига; доирасиз — ҳар қандай', () async {
      final api = FakeSupermarketApi()
        ..catalogOffers = _mixed
        ..catalogVersion = 5;
      await SmCatalogCache.get(api, regionId: 'xorazm');
      expect(SmCatalogCache.peek(api, regionId: 'toshkent'), isNotNull, reason: 'глобал');
      api.regionScoped = true;
      await SmCatalogCache.get(api, regionId: 'xorazm');
      expect(SmCatalogCache.peek(api, regionId: 'xorazm')?.regionId, 'xorazm');
      expect(SmCatalogCache.peek(api, regionId: 'toshkent'), isNull);
      expect(SmCatalogCache.peek(api), isNotNull, reason: 'таксономия учун (smTaxonomyCachedOrLoad)');
      expect(SmCatalogCache.peek(api, regionId: ''), isNull, reason: 'вилоятсиз харидорга вилоят каталоги тўлиқ эмас');
    });

    test('бир вақтдаги сўровлар: ўша вилоят — битта юклаш; бошқа вилоят — кейин ўз доирасида', () async {
      final api = FakeSupermarketApi()
        ..catalogOffers = _mixed
        ..catalogVersion = 5
        ..regionScoped = true;
      final f1 = SmCatalogCache.get(api, regionId: 'xorazm');
      final f2 = SmCatalogCache.get(api, regionId: 'xorazm');
      final f3 = SmCatalogCache.get(api, regionId: 'toshkent');
      final r = await Future.wait([f1, f2, f3]);
      expect(api.catalogRegions, ['xorazm', 'toshkent']);
      expect([r[0].regionId, r[1].regionId, r[2].regionId], ['xorazm', 'xorazm', 'toshkent']);
      expect(identical(r[0], r[1]), isTrue);
    });
  });

  group('контроллер', () {
    test('калит ўчиқ — аввалгидек глобал сўров, мижоз сузгичи харидор вилоятини кўрсатади', () async {
      final api = FakeSupermarketApi(access: _accessIn('xorazm'))..catalogOffers = _mixed;
      final c = SupermarketController(api: api);
      await c.load();
      await pumpEventQueue();
      expect(api.catalogRegions, ['']);
      expect(_shown(c), {'sample_potato', 'xo_potato', 'ava_rice', 'xo_rice'});
    });

    test('калит ёқиқ, сессиядаги рухсат вилояти маълум — шу вилоят ўқилади, вилоятсизлар кўринади', () async {
      SupermarketAccessCache.resetForTest(_accessIn('xorazm'));
      final api = FakeSupermarketApi(access: _accessIn('xorazm'))
        ..catalogOffers = _mixed
        ..regionScoped = true;
      final c = SupermarketController(api: api);
      await c.load();
      await pumpEventQueue();
      expect(api.catalogRegions, ['xorazm']);
      expect(_shown(c), {'sample_potato', 'xo_potato', 'ava_rice', 'xo_rice'});
    });

    test('калит ёқиқ, вилоят номаълум (биринчи очилиш) — глобал; рухсат вилоят берса ҳам қайта юкланмайди', () async {
      final api = FakeSupermarketApi(access: _accessIn('xorazm'))
        ..catalogOffers = _mixed
        ..regionScoped = true;
      final c = SupermarketController(api: api);
      await c.load();
      await pumpEventQueue();
      expect(api.catalogRegions, [''], reason: 'глобал каталог ҳар вилоятни қамрайди');
      expect(_shown(c), {'sample_potato', 'xo_potato', 'ava_rice', 'xo_rice'});
    });

    test('калит ёқиқ: илова ҳудуди Хоразм, сервер рухсати Тошкент — Тошкент учун жимгина қайта юкланади', () async {
      ServiceConfigHolder.setForTest(regionId: 'xorazm');
      final api = FakeSupermarketApi(access: _accessIn('toshkent'))
        ..catalogOffers = _mixed
        ..regionScoped = true;
      final c = SupermarketController(api: api);
      await c.load();
      await pumpEventQueue();
      expect(api.catalogRegions, ['xorazm', 'toshkent']);
      expect(_shown(c), {'sample_potato', 'to_potato', 'ava_rice', 'to_rice'});
    });

    test('калит ёқиқ: эски рухсат (Хоразм) билан чизилди, янги рухсат Тошкент — қайта юкланади', () async {
      SupermarketAccessCache.resetForTest(_accessIn('xorazm'));
      SupermarketAccessCache.setAtForTest(DateTime.now().subtract(const Duration(minutes: 10)));
      final api = _GatedAccessApi(_accessIn('toshkent'))
        ..catalogOffers = _mixed
        ..regionScoped = true;
      final c = SupermarketController(api: api);
      await c.load();
      expect(_shown(c), {'sample_potato', 'xo_potato', 'ava_rice', 'xo_rice'}, reason: 'дарҳол — эски рухсат');
      expect(api.catalogRegions, ['xorazm']);
      api.gate.complete();
      await pumpEventQueue();
      expect(api.catalogRegions, ['xorazm', 'toshkent']);
      expect(_shown(c), {'sample_potato', 'to_potato', 'ava_rice', 'to_rice'});
    });

    test('smBuyerRegionNow: сессиядаги рухсат; йўқ — илова ҳудуди', () {
      expect(smBuyerRegionNow(), '');
      ServiceConfigHolder.setForTest(regionId: 'xorazm');
      expect(smBuyerRegionNow(), 'xorazm');
      SupermarketAccessCache.resetForTest(_accessIn('toshkent'));
      expect(smBuyerRegionNow(), 'toshkent');
    });
  });
}
