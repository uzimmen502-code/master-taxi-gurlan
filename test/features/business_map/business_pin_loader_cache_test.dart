// ignore_for_file: subtype_of_sealed_class
// Аудит M8 (2026-12-07): бизнес харитаси ҳар камера ҳаракатида ≈2 000 ўқиш қиларди. Энди катак бўйича кеш:
// аввал ўқилган катак қайта сўралмайди, сотувчилар бир марта, 5 дақиқадан кейин янгидан; хато кешланмайди.
import 'package:ava_gurlan/features/business_map/data/business_pin_loader.dart';
import 'package:ava_gurlan/features/business_map/data/business_repository.dart';
import 'package:ava_gurlan/features/business_map/domain/business.dart';
import 'package:ava_gurlan/features/business_map/domain/business_category.dart';
import 'package:ava_gurlan/features/business_map/domain/business_pin.dart';
import 'package:ava_gurlan/utils/geo_hash.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBiz extends Fake implements BusinessRepository {
  _FakeBiz(this.rows);
  final List<Business> rows;
  final requested = <List<String>>[];
  bool fail = false;

  @override
  Future<List<Business>> fetchInCells(List<String> cells, {int limit = 400}) async {
    requested.add(List.of(cells));
    if (fail) throw StateError('offline');
    return [for (final b in rows) if (cells.contains(GeoHash.encode(b.lat, b.lng, precision: 4))) b];
  }

  @override
  Future<List<Business>> fetchRecent({int limit = 200}) async {
    requested.add(const ['recent']);
    return rows;
  }
}

class _Doc extends Fake implements QueryDocumentSnapshot<Map<String, dynamic>> {
  _Doc(this.id, this._data);
  @override
  final String id;
  final Map<String, dynamic> _data;
  @override
  Map<String, dynamic> data() => _data;
}

class _Snap extends Fake implements QuerySnapshot<Map<String, dynamic>> {
  _Snap(this.docs);
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
}

class _Query implements CollectionReference<Map<String, dynamic>> {
  _Query(this.colPath, this.db);
  final String colPath;
  final _Db db;

  @override
  dynamic noSuchMethod(Invocation i) {
    if (i.memberName == #get) {
      db.gets[colPath] = (db.gets[colPath] ?? 0) + 1;
      return Future<QuerySnapshot<Map<String, dynamic>>>.value(_Snap(db.collections[colPath] ?? const []));
    }
    if (const [#where, #orderBy, #startAt, #endAt, #limit].contains(i.memberName)) return this;
    return super.noSuchMethod(i);
  }
}

class _Db implements FirebaseFirestore {
  _Db(this.collections);
  final Map<String, List<QueryDocumentSnapshot<Map<String, dynamic>>>> collections;
  final gets = <String, int>{};

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => _Query(path, this);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError('firestore: ${invocation.memberName}');
}

Business _biz(String id, double lat, double lng) => Business(
      id: id, ownerId: '998901111111', name: id, category: BusinessCategory.food, phone: '998901111111',
      lat: lat, lng: lng, status: 'active',
    );

void main() {
  const view = MapBounds(south: 41.80, west: 60.30, north: 41.90, east: 60.50);
  // Шарққа ~0,4° сурилган камера — катакларнинг бир қисми янги.
  const panned = MapBounds(south: 41.80, west: 60.70, north: 41.90, east: 60.90);

  late _FakeBiz biz;
  late _Db db;
  late DateTime now;

  BusinessPinLoader loader() => BusinessPinLoader(businesses: biz, firestore: db, clock: () => now);

  setUp(() {
    now = DateTime(2026, 12, 7, 12);
    biz = _FakeBiz([_biz('b1', 41.85, 60.40), _biz('b2', 41.85, 60.80)]);
    db = _Db({
      'restaurants': [_Doc('r1', {'name': 'r1', 'status': 'approved', 'lat': 41.85, 'lng': 60.41})],
      'wholesale_sellers': const [],
    });
  });

  test('ўша камера қайта — ҳеч нарса қайта ўқилмайди, нуқталар бир хил', () async {
    final l = loader();
    final a = await l.load(view);
    final restGets = db.gets['restaurants']!;
    final sellerGets = db.gets['wholesale_sellers']!;
    final bizCalls = biz.requested.length;
    final b = await l.load(view);
    expect([for (final p in b.pins) p.key]..sort(), [for (final p in a.pins) p.key]..sort());
    expect(db.gets['restaurants'], restGets);
    expect(db.gets['wholesale_sellers'], sellerGets);
    expect(biz.requested.length, bizCalls);
    expect(a.pins.map((p) => p.key), containsAll(['business:b1', 'restaurant:r1']));
  });

  test('камера сурилса — фақат янги катаклар сўралади; сотувчилар қайта ўқилмайди', () async {
    final l = loader();
    await l.load(view);
    final firstCells = biz.requested.single.toSet();
    await l.load(panned);
    final second = biz.requested.last.toSet();
    expect(second.intersection(firstCells), isEmpty, reason: 'аввал ўқилган катак қайта сўралмади');
    expect(db.gets['wholesale_sellers'], 1);
    final res = await l.load(panned);
    expect(res.pins.map((p) => p.key), contains('business:b2'));
  });

  test('чегара: 5 дақиқадан кейин — кеш янгиланади (яна ўқилади)', () async {
    final l = loader();
    await l.load(view);
    now = now.add(BusinessPinLoader.cacheTtl);
    await l.load(view);
    expect(db.gets['wholesale_sellers'], 2);
    expect(biz.requested.length, 2);
  });

  test('хато кешланмайди (манфий): кейинги сафар яна сўралади', () async {
    final l = loader();
    biz.fail = true;
    final r = await l.load(view);
    expect(r.failed, contains(BusinessSource.business));
    biz.fail = false;
    final ok = await l.load(view);
    expect(ok.failed, isEmpty);
    expect(ok.pins.map((p) => p.key), contains('business:b1'));
  });
}
