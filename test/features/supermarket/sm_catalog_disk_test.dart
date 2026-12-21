// 2-тўлқин (эга 2026-12-15 «2-тўлқинни бошла»; тезлик аудити 12-14, P0 7-банд): Супермаркет каталогининг диск нусхаси
// (белги билан), парс isolate'да, таксономия сессия кеши. Белги ҳал қилади: бошқа белги / белги ўқилмаса — диск
// ишлатилмайди; maxAge (сервердан ўқилганидан) — хотирадагидек.
import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:ava_gurlan/features/supermarket/data/sm_catalog_disk.dart';
import 'package:ava_gurlan/features/supermarket/data/supermarket_repository.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_offer.dart';
import 'package:ava_gurlan/features/supermarket/domain/sm_taxonomy.dart';
import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'sm_fixture.dart';

Map<String, dynamic> _txDoc() => {
      'version': 3,
      'updatedBy': '998900000000', // ортиқча — дискка тушмайди
      'updatedAt': Timestamp(1765000000, 0),
      'categories': [
        {
          'id': 'vegetables', 'order': 1, 'icon': 'vegetables', 'names': n('Сабзавотлар'),
          'groups': [
            {'id': 'onion', 'order': 1, 'names': n('Пиёз'), 'unit': 'kg', 'step': 0.5, 'weighed': true, 'synonyms': ['piyoz']},
            {'id': 'rice', 'order': 2, 'names': n('Гуруч'), 'unit': 'kg', 'step': 1, 'varieties': [{'id': 'lazer', 'names': n('Лазер')}]},
          ],
        },
      ],
      'departments': [
        {'id': 'food', 'order': 0, 'names': n('Озиқ-овқат'), 'categoryIds': ['vegetables']},
      ],
    };

/// [SmOffer.fromMap] ўқийдиган барча майдонлар + ортиқчалари.
Map<String, dynamic> _doc(String id, {int price = 5000}) => {
      'name': 'Пиёз $id', 'smGroupId': 'onion', 'smCategoryId': 'vegetables',
      'smVariety': {'id': 'red', 'names': n('Қизил')}, 'smQuality': n('1-сорт'), 'packLabel': '5 кг', 'unit': 'kg',
      'qtyStep': 0.5, 'weighed': true, 'stock': 12.5, 'smStatus': 'active', 'active': true, 'price': price,
      'smBuyerPrice': price + 300, 'imageUrls': ['https://x/$id.jpg'], 'imageUrl': 'https://x/old.jpg',
      'priceUpdatedAt': Timestamp(1765000123, 456789000), 'priceUpdatedBy': 'admin', 'packQty': 5, 'packUnit': 'kg',
      'packKind': 'bag', 'smSample': false,
      'smSeller': {'type': 'farmer', 'farmName': 'Олтин', 'regionId': 'xorazm', 'districtId': 'gurlan', 'contract': true, 'contractUntil': '2027-01-01'},
      'smHarvestYear': 2026, 'smPacks': [1, 2, 5], 'smMinQty': 2,
      'smSpecial': {'untilMs': 1766000000000, 'volume': 100, 'note': 'акция', 'price': 4000},
      'description': 'тавсиф', 'smPartnerKey': 'k1', 'smRegionId': 'xorazm', 'smAttrs': {'brand': 'AVA', 'fat': 3.2},
      'video': {'clipId': 'c1', 'posterUrl': 'https://x/p.jpg', 'seconds': 7},
      // ортиқча майдонлар (каталогда ишлатилмайди) — дискка тушмайди
      'searchTokens': ['piyoz', 'qizil'], 'ownerPhone': '998900000000', 'updatedAt': Timestamp(1765000000, 0),
    };

SmRawCatalog _raw(List<(String, Map<String, dynamic>)> docs) =>
    (taxonomy: smTaxonomyWire(_txDoc()), offers: [for (final (id, d) in docs) (id, smOfferWire(d))]);

/// Таклифнинг барча майдонлари — солиштириш учун.
String _sig(SmOffer o) => [
      o.id, o.name, o.groupId, o.categoryId, o.varietyId, o.varietyNames, o.qualityNames, o.packLabel, o.unit, o.stepMilli,
      o.weighed, o.stockMilli, o.status, o.price, o.imageUrl, o.priceUpdatedAt?.microsecondsSinceEpoch, o.priceUpdatedBy,
      o.packQtyMilli, o.packUnit, o.packKind, o.sample, o.seller?.type, o.seller?.farmName, o.seller?.regionId,
      o.seller?.districtId, o.seller?.contract, o.seller?.contractUntil, o.harvestYear, o.packsMilli, o.minQtyMilli,
      o.special?.untilMs, o.special?.volumeMilli, o.special?.note, o.special?.price, o.description, o.imageUrls,
      o.partnerKey, o.attrs, o.regionId, o.video?.clipId, o.video?.posterUrl, o.video?.seconds,
    ].join('|');

String _txSig(SmTaxonomy t) => [
      t.version,
      for (final c in t.categories) ...[c.id, c.names, for (final g in c.groups) '${g.id}/${g.unit}/${g.stepMilli}/${g.varieties.length}'],
      for (final d in t.departments) '${d.id}:${d.categoryIds}',
    ].join('|');

/// Ўқилган калитларни ёзиб борувчи карта (fromMap қайси майдонларни ўқишини текшириш учун).
class _RecMap extends MapBase<String, dynamic> {
  _RecMap(this._m);
  final Map<String, dynamic> _m;
  final read = <String>{};
  @override
  dynamic operator [](Object? key) {
    if (key is String) read.add(key);
    return _m[key];
  }

  @override
  bool containsKey(Object? key) {
    if (key is String) read.add(key);
    return _m.containsKey(key);
  }

  @override
  void operator []=(String key, dynamic value) => _m[key] = value;
  @override
  void clear() => _m.clear();
  @override
  Iterable<String> get keys => _m.keys;
  @override
  dynamic remove(Object? key) => _m.remove(key);
}

/// Ҳом каталог берадиган сохта API (иловадаги [FirebaseSupermarketApi] ўрнида): тармоқ ўқишлари санаб борилади.
class _RawApi extends FakeSupermarketApi implements SmRawCatalogApi {
  _RawApi({int? version}) {
    catalogVersion = version;
  }

  int rawLoads = 0;
  int taxLoads = 0;
  List<(String, Map<String, dynamic>)> docs = [('a1', _doc('a1')), ('a2', _doc('a2', price: 7000))];

  @override
  Future<SmRawCatalog> loadRawCatalog() async {
    rawLoads++;
    return _raw(docs);
  }

  @override
  Future<SmTaxonomy> loadTaxonomy() async {
    taxLoads++;
    return super.loadTaxonomy();
  }
}

class _TaxApi extends FakeSupermarketApi {
  int taxLoads = 0;
  @override
  Future<SmTaxonomy> loadTaxonomy() async {
    taxLoads++;
    return smTaxonomyFixture;
  }
}

/// Белги жавоби [gate] очилгунча кутади (секин тармоқ).
class _GatedMarkApi extends _TaxApi {
  Completer<void> gate = Completer<void>();
  @override
  Future<int?> loadCatalogVersion() async {
    final g = gate;
    versionReads++;
    await g.future;
    return catalogVersion;
  }
}

Future<void> _waitFor(bool Function() ok) async {
  for (var i = 0; i < 300 && !ok(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('sm_catalog_disk_test');
    SmCatalogCache.resetForTest();
    SmCatalogCache.diskForTest = SmCatalogDiskStore(() async => dir);
  });

  tearDown(() {
    SmCatalogCache.resetForTest();
    SmCatalogCache.diskForTest = null;
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  File file(int v) => File(p.join(dir.path, '$v.json'));

  group('майдонлар рўйхати (ягона манба)', () {
    test('SmOffer.fromMap ўқийдиган ҳар калит SmOffer.fields да; SmTaxonomy.fromMap — SmTaxonomy.fields да', () {
      final m = _RecMap(_doc('x'));
      SmOffer.fromMap('x', m, buyer: true);
      expect(m.read.difference(SmOffer.fields.toSet()), isEmpty, reason: 'fromMap\'га янги майдон — fields\'га ҳам');
      final t = _RecMap(_txDoc());
      SmTaxonomy.fromMap(t);
      expect(t.read.difference(SmTaxonomy.fields.toSet()), isEmpty);
    });

    test('ортиқча майдонлар (телефон, қидирув сўзлари, вақт белгилари) дискка/isolate\'га юборилмайди', () {
      final w = smOfferWire(_doc('x'));
      expect(w.keys, isNot(contains('ownerPhone')));
      expect(w.keys, isNot(contains('searchTokens')));
      expect(smTaxonomyWire(_txDoc())!.keys.toSet(), {'version', 'categories', 'departments'});
    });
  });

  group('парс isolate\'да — натижа бир хил', () {
    test('compute(smDecodeRawCatalog) = аввалги UI thread парси (барча майдонлар, Timestamp аниқ)', () async {
      final docs = [('a1', _doc('a1')), ('a2', _doc('a2', price: 7000))];
      final tx = SmTaxonomy.fromMap(_txDoc());
      final direct = [
        for (final (id, d) in docs) SmOffer.fromMap(id, d, group: tx.group(d['smGroupId'] as String), buyer: true),
      ];
      final r = await compute(smDecodeRawCatalog, (raw: _raw(docs), version: 7, fetchedMs: 1765000000000));
      expect(r.offers.map(_sig).toList(), direct.map(_sig).toList());
      expect(_txSig(r.taxonomy), _txSig(tx));
      expect(r.offers.first.price, 5300, reason: 'харидор нархи (smBuyerPrice)');
      expect(r.bytes, isNotNull, reason: 'белги бор — диск учун JSON');
      final noDisk = await compute(smDecodeRawCatalog, (raw: _raw(docs), version: null, fetchedMs: 0));
      expect(noDisk.bytes, isNull, reason: 'белгисиз — дискка ёзилмайди');
    });

    test('диск файли → модел: тармоқдагидек; бошқа белги / бузилган файл — null', () async {
      final docs = [('a1', _doc('a1'))];
      final enc = smDecodeRawCatalog((raw: _raw(docs), version: 7, fetchedMs: 1765000000000));
      final f = file(7)..writeAsBytesSync(enc.bytes!);
      final back = await compute(smReadCatalogFile, (path: f.path, version: 7));
      expect(back, isNotNull);
      expect(back!.offers.map(_sig).toList(), enc.offers.map(_sig).toList());
      expect(back.offers.single.priceUpdatedAt, Timestamp(1765000123, 456789000).toDate());
      expect(_txSig(back.taxonomy), _txSig(enc.taxonomy));
      expect(back.fetchedMs, 1765000000000);
      expect(smReadCatalogFile((path: f.path, version: 8)), isNull, reason: 'бошқа белги');
      f.writeAsStringSync('{"f":1,"version":7');
      expect(smReadCatalogFile((path: f.path, version: 7)), isNull, reason: 'бузилган');
    });
  });

  group('диск кеши (белги билан)', () {
    test('илова қайта очилди, белги бир хил — каталог ДИСКДАН, тармоқ ўқиши йўқ (фақат белги)', () async {
      final api = _RawApi(version: 5);
      final first = await SmCatalogCache.get(api);
      expect(api.rawLoads, 1);
      await _waitFor(() => file(5).existsSync());
      expect(file(5).existsSync(), isTrue, reason: 'белги билан дискка ёзилди');

      SmCatalogCache.resetForTest(); // хотира тозаланди — илова қайта очилгандек
      final api2 = _RawApi(version: 5);
      final again = await SmCatalogCache.get(api2);
      expect(api2.rawLoads, 0, reason: '2000 таклиф қайта ўқилмади');
      expect(api2.versionReads, 1, reason: 'фақат белги (1 ҳужжат)');
      expect(again.version, 5);
      expect(again.data.offers.map(_sig).toList(), first.data.offers.map(_sig).toList());
      expect(again.fetched.millisecondsSinceEpoch, first.fetched.millisecondsSinceEpoch,
          reason: 'maxAge сервердан ўқилган вақтдан ҳисобланади (дискдан эмас)');
      await SmCatalogCache.get(api2);
      expect(api2.rawLoads, 0, reason: 'кейинги очилиш — хотирадан');
    });

    test('белги ўзгарди — диск нусхаси ишлатилмайди, янгиси юкланади ва эски файл ўчирилади', () async {
      await SmCatalogCache.get(_RawApi(version: 5));
      await _waitFor(() => file(5).existsSync());
      SmCatalogCache.resetForTest();
      final api = _RawApi(version: 6)..docs = [('b1', _doc('b1', price: 9000))];
      final c = await SmCatalogCache.get(api);
      expect(api.rawLoads, 1);
      expect(c.data.offers.single.id, 'b1');
      expect(c.version, 6);
      await _waitFor(() => file(6).existsSync() && !file(5).existsSync());
      expect(file(6).existsSync(), isTrue);
      expect(file(5).existsSync(), isFalse, reason: 'эски белги нусхаси қолмайди');
    });

    test('белги ўқилмади (тармоқ) ёки ҳужжат йўқ — диск ишлатилмайди (белги ҳал қилади)', () async {
      await SmCatalogCache.get(_RawApi(version: 5));
      await _waitFor(() => file(5).existsSync());
      SmCatalogCache.resetForTest();
      final offline = _RawApi(version: 5)..catalogVersionError = Exception('offline');
      await SmCatalogCache.get(offline);
      expect(offline.rawLoads, 1);
      SmCatalogCache.resetForTest();
      final noMark = _RawApi();
      final c = await SmCatalogCache.get(noMark);
      expect(noMark.rawLoads, 1);
      expect(c.version, isNull);
    });

    test('чегара: дискдаги нусха сервердан ўқилганидан maxAge ўтган — ишлатилмайди (хотирадаги қоида)', () async {
      final now = DateTime.now();
      final store = SmCatalogDiskStore(() async => dir);
      final old = smDecodeRawCatalog((
        raw: _raw([('o1', _doc('o1'))]),
        version: 5,
        fetchedMs: now.subtract(SmCatalogCache.maxAge + const Duration(minutes: 1)).millisecondsSinceEpoch,
      ));
      await store.write(5, old.bytes!);
      expect(await store.read(5, now: now, maxAge: SmCatalogCache.maxAge), isNull);
      final fresh = smDecodeRawCatalog((
        raw: _raw([('o1', _doc('o1'))]),
        version: 5,
        fetchedMs: now.subtract(SmCatalogCache.maxAge - const Duration(minutes: 1)).millisecondsSinceEpoch,
      ));
      await store.write(5, fresh.bytes!);
      expect(await store.read(5, now: now, maxAge: SmCatalogCache.maxAge), isNotNull);
      expect(await store.read(6, now: now, maxAge: SmCatalogCache.maxAge), isNull, reason: 'бошқа белги');
      final api = _RawApi(version: 5);
      SmCatalogCache.diskForTest = store;
      await store.write(5, old.bytes!);
      await SmCatalogCache.get(api);
      expect(api.rawLoads, 1, reason: 'эски — сервердан');
    });

    test('пастга тортиб янгилаш (force) — диск бўлса ҳам сервердан', () async {
      await SmCatalogCache.get(_RawApi(version: 5));
      await _waitFor(() => file(5).existsSync());
      SmCatalogCache.resetForTest();
      final api = _RawApi(version: 5);
      await SmCatalogCache.get(api, force: true);
      expect(api.rawLoads, 1);
    });

    test('дисксиз (веб) — аввалгидек сервердан, парс isolate\'да', () async {
      SmCatalogCache.diskForTest = null;
      final api = _RawApi(version: 5);
      final c = await SmCatalogCache.get(api);
      expect(api.rawLoads, 1);
      expect(c.data.offers.length, 2);
      expect(dir.listSync(), isEmpty);
    });
  });

  group('таксономия сессия кеши (белги бўйича)', () {
    // Эга 2026-12-22: stale-while-revalidate — кешдаги нусха дарҳол, белги ва қайта юклаш ФОНДА ([SmTaxonomyCache.idle]).
    test('белги бир хил — 158 KB қайта ўқилмайди; белги ўзгарса — қайта (фонда); белгисиз — 10 дақиқа қоидаси', () async {
      final api = _TaxApi()..catalogVersion = 3;
      await smTaxonomyCachedOrLoad(api);
      expect(api.taxLoads, 1);
      await smTaxonomyCachedOrLoad(api);
      await SmTaxonomyCache.idle;
      expect([api.taxLoads, api.versionReads], [1, 2], reason: 'фақат белги');
      api.catalogVersion = 4;
      final stale = await smTaxonomyCachedOrLoad(api);
      expect(identical(stale, smTaxonomyFixture), isTrue, reason: 'эски нусха дарҳол (кутилмади)');
      await SmTaxonomyCache.idle;
      expect(api.taxLoads, 2, reason: 'таксономия ўзгарди (trigger белгини оширди) — фонда қайта юкланди');
      api.catalogVersionError = Exception('offline');
      await smTaxonomyCachedOrLoad(api);
      await SmTaxonomyCache.idle;
      expect(api.taxLoads, 2, reason: 'белги ўқилмади — 10 дақиқа ичида кешдан');
    });

    test('кешдаги нусха белгини КУТМАЙДИ; фондаги текширув бир вақтда битта', () async {
      final api = _GatedMarkApi()..catalogVersion = 3;
      api.gate.complete();
      await smTaxonomyCachedOrLoad(api);
      api.gate = Completer<void>();
      final reads = api.versionReads;
      await smTaxonomyCachedOrLoad(api).timeout(const Duration(seconds: 1));
      await smTaxonomyCachedOrLoad(api).timeout(const Duration(seconds: 1));
      expect(api.versionReads - reads, 1, reason: 'иккинчи текширув биринчиси тугагунча бошланмайди');
      api.gate.complete();
      await SmTaxonomyCache.idle;
      expect(api.taxLoads, 1);
    });

    test('илова қайта очилди (хотира бўш): таксономия ДИСКДАН белгини кутмай; белги фонда, бир хил — тармоқ йўқ', () async {
      await SmCatalogCache.get(_RawApi(version: 5));
      await _waitFor(() => file(5).existsSync());
      SmCatalogCache.resetForTest();
      final api = _RawApi(version: 5);
      final tx = await smTaxonomyCachedOrLoad(api);
      expect(_txSig(tx), _txSig(SmTaxonomy.fromMap(smTaxonomyWire(_txDoc()))));
      await SmTaxonomyCache.idle;
      expect(api.taxLoads, 0, reason: '158 KB тармоқдан ўқилмади');
      expect(api.rawLoads, 0);
      expect(api.versionReads, 1, reason: 'фақат белги (фонда)');
      api.catalogVersion = 6;
      await smTaxonomyCachedOrLoad(api);
      await SmTaxonomyCache.idle;
      expect(api.taxLoads, 1, reason: 'белги ўзгарди — фонда қайта юкланди');
    });

    test('диск файли йўқ ёки эски — аввалгидек (белги, кейин таксономия)', () async {
      final api = _RawApi(version: 5);
      await smTaxonomyCachedOrLoad(api);
      expect([api.versionReads, api.taxLoads], [1, 1]);
      final store = SmCatalogDiskStore(() async => dir);
      final now = DateTime.now();
      final old = smDecodeRawCatalog((
        raw: _raw([('o1', _doc('o1'))]),
        version: 5,
        fetchedMs: now.subtract(SmTaxonomyCache.staleMax + const Duration(hours: 1)).millisecondsSinceEpoch,
      ));
      await store.write(5, old.bytes!);
      expect(await store.readLatestTaxonomy(now: now, maxAge: SmTaxonomyCache.staleMax), isNull);
      final fresh = smDecodeRawCatalog((raw: _raw([('o1', _doc('o1'))]), version: 7, fetchedMs: now.millisecondsSinceEpoch));
      await store.write(7, fresh.bytes!);
      final d = await store.readLatestTaxonomy(now: now, maxAge: SmTaxonomyCache.staleMax);
      expect(d?.version, 7);
    });

    test('бир вақтдаги сўровлар — битта юклаш; бошқа API — ўз кеши', () async {
      final api = _TaxApi()..catalogVersion = 3;
      await Future.wait([smTaxonomyCachedOrLoad(api), smTaxonomyCachedOrLoad(api)]);
      expect(api.taxLoads, 1);
      final other = _TaxApi()..catalogVersion = 3;
      await smTaxonomyCachedOrLoad(other);
      expect(other.taxLoads, 1);
    });
  });
}
